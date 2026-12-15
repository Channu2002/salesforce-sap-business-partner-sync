public with sharing class SAPBulkSyncController {

    public class BulkSubmitResult {
        @AuraEnabled public Boolean success;
        @AuraEnabled public String message;
        @AuraEnabled public Id bulkJobId;
        @AuraEnabled public Integer totalRecords;
        @AuraEnabled public Integer eligibleRecords;
        @AuraEnabled public Integer skippedRecords;
    }

    @AuraEnabled(cacheable=true)
    public static List<Account> getAccountsForBulkSync(String searchKey, String statusFilter, Integer queryLimit) {
        Integer lim = (queryLimit != null && queryLimit > 0 && queryLimit <= 200) ? queryLimit : 100;
        String searchPattern = String.isNotBlank(searchKey) ? '%' + String.escapeSingleQuotes(searchKey.trim()) + '%' : null;

        String query = 'SELECT Id, Name, Industry, Type, SAP_Sync_Status__c, SAP_Business_Partner_ID__c, ' +
                       'SAP_Last_Sync_Error__c, SAP_Active_Request_ID__c, LastModifiedDate ' +
                       'FROM Account WHERE ';

        List<String> conditions = new List<String>();

        if (String.isNotBlank(searchPattern)) {
            conditions.add('Name LIKE :searchPattern');
        }

        if (String.isNotBlank(statusFilter) && statusFilter != 'ALL') {
            if (statusFilter == 'Not Synced') {
                conditions.add('(SAP_Sync_Status__c = \'Not Synced\' OR SAP_Sync_Status__c = null)');
            } else if (statusFilter == 'Processing') {
                conditions.add('(SAP_Sync_Status__c = \'Processing\' OR SAP_Sync_Status__c = \'Queued\')');
            } else {
                conditions.add('SAP_Sync_Status__c = :statusFilter');
            }
        }

        if (conditions.isEmpty()) {
            query += 'Id != null ';
        } else {
            query += String.join(conditions, ' AND ');
        }

        query += ' ORDER BY Name ASC LIMIT :lim';

        return Database.query(query);
    }

    @AuraEnabled
    public static BulkSubmitResult submitBulkSync(List<Id> accountIds) {
        BulkSubmitResult result = new BulkSubmitResult();

        if (accountIds == null || accountIds.isEmpty()) {
            result.success = false;
            result.message = 'No Accounts selected for synchronization.';
            return result;
        }

        if (accountIds.size() > 200) {
            result.success = false;
            result.message = 'A maximum of 200 Accounts can be synchronized in a single bulk batch.';
            return result;
        }

        try {
            String dispatchToken = generateUUID();

            // 1. Create the parent SAP_Bulk_Job__c record
            SAP_Bulk_Job__c bulkJob = new SAP_Bulk_Job__c(
                Status__c = 'Queued',
                Requested_By__c = UserInfo.getUserId(),
                Total_Records__c = accountIds.size(),
                Started_At__c = System.now(),
                Cancel_Requested__c = false
            );
            insert bulkJob;

            // 2. Query Accounts with row locks (SELECT ... FOR UPDATE)
            List<Account> accounts = [
                SELECT Id, Name, SAP_Business_Partner_ID__c, SAP_Active_Request_ID__c, SAP_Sync_Status__c
                FROM Account
                WHERE Id IN :accountIds
                FOR UPDATE
            ];

            List<SAP_Integration_Log__c> logsToInsert = new List<SAP_Integration_Log__c>();
            List<Account> accountsToLock = new List<Account>();

            for (Account acc : accounts) {
                // Eligibility checks: Must have Name, no SAP BP ID yet, no in-flight lock
                if (String.isNotBlank(acc.SAP_Business_Partner_ID__c) ||
                    String.isNotBlank(acc.SAP_Active_Request_ID__c) ||
                    String.isBlank(acc.Name)) {
                    continue; // Skip ineligible account
                }

                String requestId = generateUUID();
                String correlationId = generateUUID();

                SAP_Integration_Log__c log = new SAP_Integration_Log__c(
                    Account__c = acc.Id,
                    Bulk_Job__c = bulkJob.Id,
                    Status__c = 'Queued',
                    Request_ID__c = requestId,
                    Correlation_ID__c = correlationId,
                    Dispatch_Token__c = dispatchToken,
                    Attempt_Number__c = 1,
                    External_Reference__c = 'SF-' + acc.Id,
                    Integration_Type__c = 'Bulk Business Partner',
                    Dispatched_At__c = System.now(),
                    Reconcile_Required__c = false,
                    Retry_Eligible__c = false
                );
                logsToInsert.add(log);

                accountsToLock.add(new Account(
                    Id = acc.Id,
                    SAP_Active_Request_ID__c = requestId,
                    SAP_Sync_Status__c = 'Queued'
                ));
            }

            Integer eligibleCount = logsToInsert.size();
            Integer skippedCount = accountIds.size() - eligibleCount;

            bulkJob.Eligible_Records__c = eligibleCount;
            bulkJob.Skipped_Count__c = skippedCount;

            if (eligibleCount == 0) {
                bulkJob.Status__c = 'Completed';
                bulkJob.Completed_At__c = System.now();
                bulkJob.Error_Summary__c = 'No eligible accounts found. Selected accounts may already be synchronized or in-flight.';
                update bulkJob;

                result.success = false;
                result.bulkJobId = bulkJob.Id;
                result.totalRecords = accountIds.size();
                result.eligibleRecords = 0;
                result.skippedRecords = skippedCount;
                result.message = 'No eligible Accounts to synchronize. Selected records already have an SAP ID or are currently processing.';
                return result;
            }

            // Persist logs and account lock markers
            insert logsToInsert;
            update accountsToLock;

            // Enqueue batch processor (scope size 5: up to 5 callouts per batch execute)
            SAPBusinessPartnerBatch batchJob = new SAPBusinessPartnerBatch(bulkJob.Id, dispatchToken);
            Id batchJobId = Database.executeBatch(batchJob, 5);

            bulkJob.Batch_Job_ID__c = String.valueOf(batchJobId);
            bulkJob.Status__c = 'Queued';
            update bulkJob;

            result.success = true;
            result.bulkJobId = bulkJob.Id;
            result.totalRecords = accountIds.size();
            result.eligibleRecords = eligibleCount;
            result.skippedRecords = skippedCount;
            result.message = 'Bulk synchronization initiated for ' + eligibleCount + ' account(s).' +
                             (skippedCount > 0 ? ' (' + skippedCount + ' ineligible record(s) skipped)' : '');

        } catch (Exception e) {
            result.success = false;
            result.message = 'Failed to submit bulk synchronization: ' + e.getMessage();
        }

        return result;
    }

    @AuraEnabled
    public static SAP_Bulk_Job__c getBulkJobStatus(Id bulkJobId) {
        if (bulkJobId == null) {
            return null;
        }

        return [
            SELECT Id, Name, Status__c, Total_Records__c, Eligible_Records__c,
                   Success_Count__c, Failed_Count__c, Skipped_Count__c,
                   Started_At__c, Completed_At__c, Error_Summary__c,
                   Batch_Job_ID__c, Cancel_Requested__c
            FROM SAP_Bulk_Job__c
            WHERE Id = :bulkJobId
            LIMIT 1
        ];
    }

    @AuraEnabled(cacheable=true)
    public static List<SAP_Bulk_Job__c> getRecentBulkJobs() {
        return [
            SELECT Id, Name, Status__c, Total_Records__c, Eligible_Records__c,
                   Success_Count__c, Failed_Count__c, Skipped_Count__c,
                   Started_At__c, Completed_At__c, Error_Summary__c, CreatedDate
            FROM SAP_Bulk_Job__c
            ORDER BY CreatedDate DESC
            LIMIT 15
        ];
    }

    @AuraEnabled
    public static Boolean cancelBulkJob(Id bulkJobId) {
        if (bulkJobId == null) {
            return false;
        }

        SAP_Bulk_Job__c job = [
            SELECT Id, Status__c, Batch_Job_ID__c, Cancel_Requested__c
            FROM SAP_Bulk_Job__c
            WHERE Id = :bulkJobId
            LIMIT 1
        ];

        job.Cancel_Requested__c = true;
        job.Status__c = 'Cancelled';
        job.Completed_At__c = System.now();
        update job;

        // Cancel any pending Queued logs
        List<SAP_Integration_Log__c> queuedLogs = [
            SELECT Id, Status__c, Account__c
            FROM SAP_Integration_Log__c
            WHERE Bulk_Job__c = :bulkJobId AND Status__c = 'Queued'
        ];

        if (!queuedLogs.isEmpty()) {
            List<Account> accountsToRelease = new List<Account>();
            for (SAP_Integration_Log__c l : queuedLogs) {
                l.Status__c = 'Cancelled';
                accountsToRelease.add(new Account(
                    Id = l.Account__c,
                    SAP_Active_Request_ID__c = null,
                    SAP_Sync_Status__c = 'Not Synced'
                ));
            }
            update queuedLogs;
            update accountsToRelease;
        }

        // Abort the Async Apex Batch Job if running
        if (String.isNotBlank(job.Batch_Job_ID__c)) {
            try {
                System.abortJob(job.Batch_Job_ID__c);
            } catch (Exception ex) {
                // Job might have already completed
            }
        }

        return true;
    }

    private static String generateUUID() {
        Blob b = Crypto.generateAesKey(128);
        String h = EncodingUtil.convertToHex(b);
        return h.substring(0,8) + '-' + h.substring(8,12) + '-' + h.substring(12,16) + '-' + h.substring(16,20) + '-' + h.substring(20,32);
    }
}

