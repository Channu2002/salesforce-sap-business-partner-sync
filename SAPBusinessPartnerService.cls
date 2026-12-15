public with sharing class SAPBusinessPartnerService {

    public static SAPIntegrationRequestService.RegistrationResult requestSync(Id accountId) {
        return SAPIntegrationRequestService.registerSingleSync(accountId);
    }

    public static String buildBusinessPartnerPayload(
        Id accountId,
        String businessPartnerGrouping
    ) {
        Account acc = [
            SELECT Id, Name, SAP_Business_Partner_ID__c
            FROM Account
            WHERE Id = :accountId
            LIMIT 1
        ];

        if (String.isNotBlank(acc.SAP_Business_Partner_ID__c)) {
            throw new IllegalArgumentException(
                'This Account already has an SAP Business Partner ID: ' + acc.SAP_Business_Partner_ID__c
            );
        }

        if (String.isBlank(acc.Name)) {
            throw new IllegalArgumentException('Account name is required.');
        }

        if (String.isBlank(businessPartnerGrouping)) {
            throw new IllegalArgumentException('Business Partner grouping is required.');
        }

        Map<String, Object> payload = new Map<String, Object>{
            'BusinessPartnerCategory' => '2',
            'BusinessPartnerGrouping' => businessPartnerGrouping,
            'OrganizationBPName1' => acc.Name,
            'SearchTerm1' => 'SF-' + acc.Id
        };

        return JSON.serialize(payload);
    }

    public static SAPBusinessPartnerApi.ApiResult syncAccount(
        Id accountId,
        String businessPartnerGrouping
    ) {
        Account acc = [
            SELECT Id, Name, SAP_Business_Partner_ID__c, SAP_Sync_Status__c, SAP_Last_Sync_Error__c
            FROM Account
            WHERE Id = :accountId
            LIMIT 1
        ];

        String payload = buildBusinessPartnerPayload(accountId, businessPartnerGrouping);
        SAPBusinessPartnerApi.ApiResult result = SAPBusinessPartnerApi.sendCreateRequest(payload);

        // Update the Salesforce Account record based on the API outcome
        if (result.success && String.isNotBlank(result.businessPartnerId)) {
            acc.SAP_Business_Partner_ID__c = result.businessPartnerId;
            acc.SAP_Sync_Status__c = 'Synced';
            acc.SAP_Last_Sync_At__c = System.now();
            acc.SAP_Last_Sync_Error__c = null;
            acc.SAP_Active_Request_ID__c = null;
        } else {
            acc.SAP_Sync_Status__c = 'Failed';
            acc.SAP_Last_Sync_Error__c = result.errorMessage;
        }

        update acc;
        return result;
    }
}
