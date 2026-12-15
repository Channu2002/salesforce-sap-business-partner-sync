public with sharing class SAPIntegrationRecoveryService {

    public class ReconcileResult {
        @AuraEnabled public Boolean success;
        @AuraEnabled public String message;
        @AuraEnabled public String businessPartnerId;
        @AuraEnabled public Boolean wasFoundInSAP;
    }

    public static Integer reconcileStaleLocks() {
        Datetime threshold = System.now().addMinutes(-15);

        // 1. Recover stale in-flight integration logs
        List<SAP_Integration_Log__c> staleLogs = [
            SELECT Id, Account__c, Status__c, Dispatched_At__c, Error_Message__c
            FROM SAP_Integration_Log__c
            WHERE Status__c = 'Processing'
              AND Dispatched_At__c < :threshold
            LIMIT 100
        ];

        for (SAP_Integration_Log__c log : staleLogs) {
            log.Status__c = 'Failed';
            log.Reconcile_Required__c = true;
            log.Retry_Eligible__c = true;
            log.Outcome_Class__c = 'Ambiguous';
            log.Error_Message__c = 'Execution timed out or aborted in-flight. Flagged for safe external reconciliation.';
            log.Next_Retry_At__c = System.now().addMinutes(2);
        }

        if (!staleLogs.isEmpty()) {
            Database.update(staleLogs, false);
        }

        // 2. Clear stale lock markers on Accounts
        List<Account> staleAccounts = [
            SELECT Id, SAP_Active_Request_ID__c, SAP_Sync_Status__c
            FROM Account
            WHERE SAP_Active_Request_ID__c != null
              AND LastModifiedDate < :threshold
            LIMIT 100
        ];

        for (Account acc : staleAccounts) {
            acc.SAP_Active_Request_ID__c = null;
            if (acc.SAP_Sync_Status__c == 'Processing' || acc.SAP_Sync_Status__c == 'Queued') {
                acc.SAP_Sync_Status__c = 'Retry Pending';
            }
        }

        if (!staleAccounts.isEmpty()) {
            Database.update(staleAccounts, false);
        }

        return staleLogs.size() + staleAccounts.size();
    }

    @AuraEnabled
    public static ReconcileResult reconcileAccount(Id accountId) {
        ReconcileResult result = new ReconcileResult();

        if (accountId == null) {
            result.success = false;
            result.message = 'Account ID is required.';
            return result;
        }

        try {
            Account acc = [
                SELECT Id, Name, SAP_Business_Partner_ID__c, SAP_Active_Request_ID__c, SAP_Sync_Status__c
                FROM Account
                WHERE Id = :accountId
                LIMIT 1
            ];

            // 1. Check if already has SAP ID locally
            if (String.isNotBlank(acc.SAP_Business_Partner_ID__c)) {
                acc.SAP_Sync_Status__c = 'Synced';
                acc.SAP_Active_Request_ID__c = null;
                update acc;

                result.success = true;
                result.wasFoundInSAP = true;
                result.businessPartnerId = acc.SAP_Business_Partner_ID__c;
                result.message = 'Account is already synchronized with SAP Business Partner ID: ' + acc.SAP_Business_Partner_ID__c;
                return result;
            }

            // 2. Query SAP by External Reference (SF-<AccountId>)
            String externalRef = 'SF-' + acc.Id;
            SAPBusinessPartnerApi.ApiResult apiRes = SAPBusinessPartnerApi.lookupByExternalReference(externalRef);

            if (apiRes.success && String.isNotBlank(apiRes.businessPartnerId)) {
                // Record exists in SAP! Recover local state
                acc.SAP_Business_Partner_ID__c = apiRes.businessPartnerId;
                acc.SAP_Sync_Status__c = 'Synced';
                acc.SAP_Last_Sync_At__c = System.now();
                acc.SAP_Last_Sync_Error__c = null;
                acc.SAP_Active_Request_ID__c = null; // Release lock
                update acc;

                // Log the recovery
                SAP_Integration_Log__c log = new SAP_Integration_Log__c(
                    Account__c = acc.Id,
                    Status__c = 'Synced',
                    Outcome_Class__c = 'Recovered',
                    SAP_Business_Partner_ID__c = apiRes.businessPartnerId,
                    External_Reference__c = externalRef,
                    Integration_Type__c = 'Reconcile Business Partner',
                    HTTP_Status_Code__c = apiRes.statusCode,
                    Dispatched_At__c = System.now(),
                    Completed_At__c = System.now()
                );
                insert log;

                result.success = true;
                result.wasFoundInSAP = true;
                result.businessPartnerId = apiRes.businessPartnerId;
                result.message = 'Account successfully reconciled! Found existing Business Partner in SAP: ' + apiRes.businessPartnerId;
            } else {
                // Record does NOT exist in SAP: release lock so user can re-sync safely
                acc.SAP_Active_Request_ID__c = null;
                if (acc.SAP_Sync_Status__c == 'Processing' || acc.SAP_Sync_Status__c == 'Queued') {
                    acc.SAP_Sync_Status__c = 'Not Synced';
                }
                update acc;

                result.success = true;
                result.wasFoundInSAP = false;
                result.message = 'Account was not found in SAP. Any stale locks have been released and the Account is ready for synchronization.';
            }

        } catch (Exception e) {
            result.success = false;
            result.message = 'Reconciliation failed: ' + e.getMessage();
        }

        return result;
    }
}

