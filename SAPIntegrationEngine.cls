public with sharing class SAPIntegrationEngine {

    public static void process(List<Id> logIds, String dispatchToken) {
        process(logIds, dispatchToken, null);
    }

    public static void process(List<Id> logIds, String dispatchToken, String asyncJobId) {
        if (logIds == null || logIds.isEmpty()) {
            return;
        }

        // 1. Query Logs and related Accounts (Queries only, NO DML before callouts!)
        List<SAP_Integration_Log__c> logs = [
            SELECT Id, Account__c, Bulk_Job__c, Status__c, Request_ID__c, Correlation_ID__c,
                   Attempt_Number__c, Dispatch_Token__c, Outcome_Class__c, HTTP_Status_Code__c,
                   Error_Message__c, SAP_Business_Partner_ID__c, External_Reference__c,
                   Reconcile_Required__c, Retry_Eligible__c, Callout_Count__c,
                   Started_At__c, Completed_At__c, Dispatched_At__c, SAP_Duration_Ms__c,
                   Async_Job_ID__c,
                   Account__r.Id, Account__r.Name, Account__r.SAP_Business_Partner_ID__c,
                   Account__r.SAP_Active_Request_ID__c
            FROM SAP_Integration_Log__c
            WHERE Id IN :logIds
        ];

        Map<Id, Account> accountsToUpdate = new Map<Id, Account>();
        List<SAP_Integration_Log__c> logsToUpdate = new List<SAP_Integration_Log__c>();

        // 2. Callout Loop (Callouts first)
        for (SAP_Integration_Log__c log : logs) {
            // Verify dispatch token and status
            if (log.Dispatch_Token__c != dispatchToken || (log.Status__c != 'Processing' && log.Status__c != 'Queued')) {
                continue;
            }

            Account acc = new Account(Id = log.Account__r.Id);
            log.Started_At__c = (log.Started_At__c == null) ? System.now() : log.Started_At__c;
            if (String.isNotBlank(asyncJobId)) {
                log.Async_Job_ID__c = asyncJobId;
            }

            // Check if Account already has an SAP ID locally
            if (String.isNotBlank(log.Account__r.SAP_Business_Partner_ID__c)) {
                log.Status__c = 'Synced';
                log.Outcome_Class__c = 'Recovered';
                log.SAP_Business_Partner_ID__c = log.Account__r.SAP_Business_Partner_ID__c;
                log.Completed_At__c = System.now();
                logsToUpdate.add(log);

                acc.SAP_Sync_Status__c = 'Synced';
                acc.SAP_Active_Request_ID__c = null;
                accountsToUpdate.put(acc.Id, acc);
                continue;
            }

            // Step 3: Reconcile check if marked Reconcile_Required
            Boolean reconciled = false;
            if (log.Reconcile_Required__c == true && String.isNotBlank(log.External_Reference__c)) {
                SAPBusinessPartnerApi.ApiResult lookupRes = 
                    SAPBusinessPartnerApi.lookupByExternalReference(log.External_Reference__c);
                log.Callout_Count__c = (log.Callout_Count__c == null ? 0 : log.Callout_Count__c) + 1;

                if (lookupRes.success && String.isNotBlank(lookupRes.businessPartnerId)) {
                    log.Status__c = 'Synced';
                    log.Outcome_Class__c = 'Recovered';
                    log.SAP_Business_Partner_ID__c = lookupRes.businessPartnerId;
                    log.HTTP_Status_Code__c = lookupRes.statusCode;
                    log.Completed_At__c = System.now();
                    log.Reconcile_Required__c = false;
                    logsToUpdate.add(log);

                    acc.SAP_Business_Partner_ID__c = lookupRes.businessPartnerId;
                    acc.SAP_Sync_Status__c = 'Synced';
                    acc.SAP_Last_Sync_At__c = System.now();
                    acc.SAP_Last_Sync_Error__c = null;
                    acc.SAP_Active_Request_ID__c = null; // Lock released
                    accountsToUpdate.put(acc.Id, acc);
                    reconciled = true;
                }
            }

            if (reconciled) {
                continue;
            }

            // Step 4: Construct OData JSON payload
            Map<String, Object> payload = new Map<String, Object>{
                'BusinessPartnerCategory' => '2',
                'BusinessPartnerGrouping' => '0001',
                'OrganizationBPName1' => log.Account__r.Name,
                'SearchTerm1' => log.External_Reference__c
            };

            // Step 5: Issue Callout
            SAPBusinessPartnerApi.ApiResult apiRes = 
                SAPBusinessPartnerApi.sendCreateRequest(JSON.serialize(payload));

            log.Callout_Count__c = (log.Callout_Count__c == null ? 0 : log.Callout_Count__c) + 1;
            log.HTTP_Status_Code__c = apiRes.statusCode;
            log.SAP_Duration_Ms__c = apiRes.durationMs;
            log.Completed_At__c = System.now();

            // Step 6: Classify Outcome (Table 19)
            if (apiRes.success && String.isNotBlank(apiRes.businessPartnerId)) {
                // Success 201 Created
                log.Status__c = 'Synced';
                log.Outcome_Class__c = 'Created';
                log.SAP_Business_Partner_ID__c = apiRes.businessPartnerId;
                log.Error_Message__c = null;
                log.Reconcile_Required__c = false;
                log.Retry_Eligible__c = false;

                acc.SAP_Business_Partner_ID__c = apiRes.businessPartnerId;
                acc.SAP_Sync_Status__c = 'Synced';
                acc.SAP_Last_Sync_At__c = System.now();
                acc.SAP_Last_Sync_Error__c = null;
                acc.SAP_Active_Request_ID__c = null; // Lock released
            } else if (apiRes.statusCode == 400) {
                // Definitive payload validation rejection
                log.Status__c = 'Failed';
                log.Outcome_Class__c = 'Rejected';
                log.Error_Message__c = apiRes.errorMessage;
                log.Retry_Eligible__c = false;
                log.Reconcile_Required__c = false;

                acc.SAP_Sync_Status__c = 'Failed';
                acc.SAP_Last_Sync_Error__c = apiRes.errorMessage;
                acc.SAP_Active_Request_ID__c = null; // Lock released
            } else if (apiRes.statusCode == 401 || apiRes.statusCode == 403) {
                // Authentication / Permission Failure
                log.Status__c = 'Requires Review';
                log.Outcome_Class__c = 'Auth Failure';
                log.Error_Message__c = apiRes.errorMessage;
                log.Retry_Eligible__c = false;

                acc.SAP_Sync_Status__c = 'Requires Review';
                acc.SAP_Last_Sync_Error__c = apiRes.errorMessage;
                // Lock held
            } else if (apiRes.statusCode == 429) {
                // Rate limited
                log.Status__c = 'Failed';
                log.Outcome_Class__c = 'Rate Limited';
                log.Error_Message__c = apiRes.errorMessage;
                log.Retry_Eligible__c = true;

                acc.SAP_Sync_Status__c = 'Retry Pending';
                acc.SAP_Last_Sync_Error__c = apiRes.errorMessage;
                // Lock held
            } else {
                // Transient / Ambiguous / Timeout
                log.Status__c = 'Failed';
                log.Outcome_Class__c = (apiRes.statusCode != null && apiRes.statusCode >= 500) 
                    ? 'Transient' : 'Ambiguous';
                log.Error_Message__c = apiRes.errorMessage;
                log.Reconcile_Required__c = true; // Lookup before next create
                log.Retry_Eligible__c = true;

                acc.SAP_Sync_Status__c = 'Retry Pending';
                acc.SAP_Last_Sync_Error__c = apiRes.errorMessage;
                // Lock held
            }

            logsToUpdate.add(log);
            accountsToUpdate.put(acc.Id, acc);
        }

        // 7. Persist Phase (DML Last: Accounts updated first, Logs updated with any Account DML issues)
        if (!accountsToUpdate.isEmpty()) {
            Database.SaveResult[] srList = Database.update(accountsToUpdate.values(), false);
            List<Account> accountsWithError = new List<Account>();

            for (Integer i = 0; i < srList.size(); i++) {
                if (!srList[i].isSuccess()) {
                    Id accId = accountsToUpdate.values()[i].Id;
                    String dmlErr = '';
                    for (Database.Error err : srList[i].getErrors()) {
                        dmlErr += err.getMessage() + '; ';
                    }
                    for (SAP_Integration_Log__c l : logsToUpdate) {
                        if (l.Account__c == accId) {
                            l.Status__c = 'Requires Review';
                            l.Outcome_Class__c = 'Conflict';
                            l.Error_Message__c = 'Account update failed: ' + dmlErr;
                            break;
                        }
                    }
                    accountsWithError.add(new Account(
                        Id = accId,
                        SAP_Sync_Status__c = 'Requires Review',
                        SAP_Last_Sync_Error__c = 'Account update failed: ' + dmlErr,
                        SAP_Active_Request_ID__c = null // Release lock so user sees the review error
                    ));
                }
            }

            if (!accountsWithError.isEmpty()) {
                Database.update(accountsWithError, false);
            }
        }

        if (!logsToUpdate.isEmpty()) {
            Database.update(logsToUpdate, false);
        }
    }
}
