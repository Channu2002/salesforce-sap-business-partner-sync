public with sharing class SAPBusinessPartnerController {

    public class SyncStatusDTO {
        @AuraEnabled public String status;
        @AuraEnabled public String businessPartnerId;
        @AuraEnabled public String lastError;
        @AuraEnabled public Datetime lastSyncAt;
        @AuraEnabled public Boolean isProcessing;
        @AuraEnabled public Boolean canSync;
        @AuraEnabled public Boolean canRetry;
    }

    @AuraEnabled(cacheable=true)
    public static SyncStatusDTO getAccountSyncStatus(Id accountId) {
        if (accountId == null) {
            return null;
        }

        Account acc = [
            SELECT Id, Name, SAP_Business_Partner_ID__c, SAP_Sync_Status__c,
                   SAP_Active_Request_ID__c, SAP_Last_Sync_At__c, SAP_Last_Sync_Error__c
            FROM Account
            WHERE Id = :accountId
            LIMIT 1
        ];

        SyncStatusDTO dto = new SyncStatusDTO();
        dto.status = String.isNotBlank(acc.SAP_Sync_Status__c) ? acc.SAP_Sync_Status__c : 'Not Synced';
        dto.businessPartnerId = acc.SAP_Business_Partner_ID__c;
        dto.lastError = acc.SAP_Last_Sync_Error__c;
        dto.lastSyncAt = acc.SAP_Last_Sync_At__c;
        
        dto.isProcessing = (acc.SAP_Sync_Status__c == 'Processing' || 
                            acc.SAP_Sync_Status__c == 'Queued' || 
                            String.isNotBlank(acc.SAP_Active_Request_ID__c));
                            
        dto.canSync = (dto.status == 'Not Synced' && 
                       String.isBlank(acc.SAP_Business_Partner_ID__c) && 
                       !dto.isProcessing);
                       
        dto.canRetry = (dto.status == 'Failed' || dto.status == 'Retry Pending') && !dto.isProcessing;

        return dto;
    }

    @AuraEnabled
    public static SAPIntegrationRequestService.RegistrationResult triggerSync(Id accountId) {
        return SAPIntegrationRequestService.registerSingleSync(accountId);
    }

    @AuraEnabled(cacheable=true)
    public static List<SAP_Integration_Log__c> getIntegrationHistory(Id accountId) {
        if (accountId == null) {
            return new List<SAP_Integration_Log__c>();
        }

        return [
            SELECT Id, Name, Attempt_Number__c, Status__c, Outcome_Class__c,
                   HTTP_Status_Code__c, SAP_Business_Partner_ID__c, Error_Message__c,
                   SAP_Duration_Ms__c, CreatedDate
            FROM SAP_Integration_Log__c
            WHERE Account__c = :accountId
            ORDER BY CreatedDate DESC
            LIMIT 10
        ];
    }
}

