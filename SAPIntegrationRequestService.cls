public with sharing class SAPIntegrationRequestService {

    public class RegistrationResult {
        public Boolean success;
        public String message;
        public Id logId;
        public String requestId;
        public String correlationId;
    }

    public static RegistrationResult registerSingleSync(Id accountId) {
        RegistrationResult result = new RegistrationResult();

        if (accountId == null) {
            result.success = false;
            result.message = 'Account ID is required.';
            return result;
        }

        try {
            // 1. Short Database Row Lock (SELECT ... FOR UPDATE)
            Account acc = [
                SELECT Id, Name, SAP_Business_Partner_ID__c, SAP_Active_Request_ID__c, SAP_Sync_Status__c
                FROM Account
                WHERE Id = :accountId
                FOR UPDATE
            ];

            // 2. Eligibility & Lock Validation
            if (String.isNotBlank(acc.SAP_Business_Partner_ID__c)) {
                result.success = false;
                result.message = 'Account already has an SAP Business Partner ID: ' + acc.SAP_Business_Partner_ID__c;
                return result;
            }

            if (String.isNotBlank(acc.SAP_Active_Request_ID__c)) {
                result.success = false;
                result.message = 'A synchronization request is already in progress for this Account.';
                return result;
            }

            if (String.isBlank(acc.Name)) {
                result.success = false;
                result.message = 'Account Name is required for SAP Business Partner creation.';
                return result;
            }

            // 3. Generate Request Identifiers
            String requestId = generateUUID();
            String correlationId = generateUUID();
            String dispatchToken = generateUUID();

            // 4. Create the Unit of Work (SAP_Integration_Log__c)
            SAP_Integration_Log__c log = new SAP_Integration_Log__c(
                Account__c = acc.Id,
                Status__c = 'Processing',
                Request_ID__c = requestId,
                Correlation_ID__c = correlationId,
                Attempt_Number__c = 1,
                Dispatch_Token__c = dispatchToken,
                Dispatched_At__c = System.now(),
                External_Reference__c = 'SF-' + acc.Id,
                Integration_Type__c = 'Create Business Partner',
                Reconcile_Required__c = false,
                Retry_Eligible__c = false
            );
            insert log;

            // 5. Update Account with In-Flight Lock Marker
            acc.SAP_Active_Request_ID__c = requestId;
            acc.SAP_Sync_Status__c = 'Processing';
            update acc;

            // 6. Enqueue Asynchronous Queueable Worker
            System.enqueueJob(new SAPBusinessPartnerQueueable(log.Id, dispatchToken));

            result.success = true;
            result.message = 'Synchronization queued successfully.';
            result.logId = log.Id;
            result.requestId = requestId;
            result.correlationId = correlationId;

        } catch (Exception e) {
            result.success = false;
            result.message = 'Registration failed: ' + e.getMessage();
        }

        return result;
    }

    private static String generateUUID() {
        Blob b = Crypto.generateAesKey(128);
        String h = EncodingUtil.convertToHex(b);
        return h.substring(0,8) + '-' + h.substring(8,12) + '-' + h.substring(12,16) + '-' + h.substring(16,20) + '-' + h.substring(20,32);
    }
}

