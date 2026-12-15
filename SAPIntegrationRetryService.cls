public with sharing class SAPIntegrationRetryService {

    public static final Integer MAX_RETRY_ATTEMPTS = 5;

    public static Integer processEligibleRetries() {
        Datetime nowTime = System.now();

        // 1. Query failed logs eligible for retry whose backoff window has passed
        List<SAP_Integration_Log__c> eligibleLogs = [
            SELECT Id, Account__c, Attempt_Number__c, Retry_Eligible__c, Next_Retry_At__c,
                   External_Reference__c, Status__c, Dispatch_Token__c, Request_ID__c,
                   Account__r.Id, Account__r.SAP_Active_Request_ID__c
            FROM SAP_Integration_Log__c
            WHERE Retry_Eligible__c = true
              AND Status__c IN ('Failed', 'Retry Pending')
              AND (Next_Retry_At__c <= :nowTime OR Next_Retry_At__c = null)
            ORDER BY Next_Retry_At__c ASC
            LIMIT 50
        ];

        if (eligibleLogs.isEmpty()) {
            return 0;
        }

        List<SAP_Integration_Log__c> logsToUpdate = new List<SAP_Integration_Log__c>();
        Map<Id, Account> accountsToUpdate = new Map<Id, Account>();
        List<SAPBusinessPartnerQueueable> queueablesToEnqueue = new List<SAPBusinessPartnerQueueable>();

        Integer dispatchedCount = 0;

        for (SAP_Integration_Log__c log : eligibleLogs) {
            Integer currentAttempt = (log.Attempt_Number__c == null) ? 1 : Integer.valueOf(log.Attempt_Number__c);

            // If max attempts exhausted, escalate to Requires Review
            if (currentAttempt >= MAX_RETRY_ATTEMPTS) {
                log.Retry_Eligible__c = false;
                log.Status__c = 'Requires Review';
                log.Outcome_Class__c = 'Ambiguous';
                log.Error_Message__c = 'Maximum retry attempts (' + MAX_RETRY_ATTEMPTS + ') exhausted. Escalated for administrator review.';
                logsToUpdate.add(log);

                accountsToUpdate.put(log.Account__c, new Account(
                    Id = log.Account__c,
                    SAP_Sync_Status__c = 'Requires Review',
                    SAP_Last_Sync_Error__c = log.Error_Message__c,
                    SAP_Active_Request_ID__c = null // Release lock so admin can act
                ));
                continue;
            }

            // Prepare next retry attempt
            Integer nextAttempt = currentAttempt + 1;
            String newDispatchToken = generateUUID();
            String newRequestId = generateUUID();

            log.Attempt_Number__c = nextAttempt;
            log.Dispatch_Token__c = newDispatchToken;
            log.Request_ID__c = newRequestId;
            log.Status__c = 'Processing';
            log.Dispatched_At__c = nowTime;
            log.Reconcile_Required__c = true; // Safety check SAP before creating
            log.Next_Retry_At__c = calculateNextRetry(nextAttempt);
            logsToUpdate.add(log);

            accountsToUpdate.put(log.Account__c, new Account(
                Id = log.Account__c,
                SAP_Active_Request_ID__c = newRequestId,
                SAP_Sync_Status__c = 'Processing'
            ));

            // Only enqueue up to the remaining async Apex limit in this execution
            if (Limits.getQueueableJobs() < Limits.getLimitQueueableJobs()) {
                System.enqueueJob(new SAPBusinessPartnerQueueable(log.Id, newDispatchToken));
                dispatchedCount++;
            }
        }

        if (!accountsToUpdate.isEmpty()) {
            Database.update(accountsToUpdate.values(), false);
        }

        if (!logsToUpdate.isEmpty()) {
            Database.update(logsToUpdate, false);
        }

        return dispatchedCount;
    }

    public static Datetime calculateNextRetry(Integer attemptNumber) {
        Integer delayMinutes = 5;
        if (attemptNumber == 2) {
            delayMinutes = 15;
        } else if (attemptNumber == 3) {
            delayMinutes = 60;
        } else if (attemptNumber >= 4) {
            delayMinutes = 240;
        }
        return System.now().addMinutes(delayMinutes);
    }

    private static String generateUUID() {
        Blob b = Crypto.generateAesKey(128);
        String h = EncodingUtil.convertToHex(b);
        return h.substring(0,8) + '-' + h.substring(8,12) + '-' + h.substring(12,16) + '-' + h.substring(16,20) + '-' + h.substring(20,32);
    }
}

