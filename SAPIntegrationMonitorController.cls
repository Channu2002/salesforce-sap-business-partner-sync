public with sharing class SAPIntegrationMonitorController {

    public class KPIData {
        @AuraEnabled public Integer totalRequests;
        @AuraEnabled public Integer totalSynced;
        @AuraEnabled public Integer totalFailed;
        @AuraEnabled public Integer totalRequiresReview;
        @AuraEnabled public Integer totalInFlight;
        @AuraEnabled public Decimal successRate;
        @AuraEnabled public Integer avgDurationMs;
    }

    @AuraEnabled(cacheable=true)
    public static KPIData getKPIs() {
        KPIData kpi = new KPIData();

        kpi.totalRequests = [SELECT count() FROM SAP_Integration_Log__c];
        kpi.totalSynced = [SELECT count() FROM SAP_Integration_Log__c WHERE Status__c = 'Synced'];
        kpi.totalFailed = [SELECT count() FROM SAP_Integration_Log__c WHERE Status__c = 'Failed'];
        kpi.totalRequiresReview = [SELECT count() FROM SAP_Integration_Log__c WHERE Status__c = 'Requires Review'];
        kpi.totalInFlight = [SELECT count() FROM SAP_Integration_Log__c WHERE Status__c IN ('Processing', 'Queued')];

        if (kpi.totalRequests > 0) {
            kpi.successRate = ((Decimal) kpi.totalSynced / (Decimal) kpi.totalRequests) * 100;
            kpi.successRate = kpi.successRate.setScale(1);
        } else {
            kpi.successRate = 0.0;
        }

        AggregateResult[] avgRes = [
            SELECT AVG(SAP_Duration_Ms__c) avgDur
            FROM SAP_Integration_Log__c
            WHERE SAP_Duration_Ms__c != null
        ];
        if (!avgRes.isEmpty() && avgRes[0].get('avgDur') != null) {
            kpi.avgDurationMs = Math.round((Double) avgRes[0].get('avgDur'));
        } else {
            kpi.avgDurationMs = 0;
        }

        return kpi;
    }

    @AuraEnabled(cacheable=true)
    public static List<SAP_Integration_Log__c> getLogs(String statusFilter, String outcomeFilter, String searchKey, Integer queryLimit) {
        Integer lim = (queryLimit != null && queryLimit > 0 && queryLimit <= 200) ? queryLimit : 50;
        String searchPattern = String.isNotBlank(searchKey) ? '%' + String.escapeSingleQuotes(searchKey.trim()) + '%' : null;

        String query = 'SELECT Id, Name, Account__c, Account__r.Name, Bulk_Job__c, Bulk_Job__r.Name, ' +
                       'Status__c, Outcome_Class__c, HTTP_Status_Code__c, SAP_Business_Partner_ID__c, ' +
                       'External_Reference__c, Attempt_Number__c, Retry_Eligible__c, Reconcile_Required__c, ' +
                       'Error_Message__c, SAP_Duration_Ms__c, CreatedDate ' +
                       'FROM SAP_Integration_Log__c WHERE ';

        List<String> conditions = new List<String>();

        if (String.isNotBlank(statusFilter) && statusFilter != 'ALL') {
            conditions.add('Status__c = :statusFilter');
        }

        if (String.isNotBlank(outcomeFilter) && outcomeFilter != 'ALL') {
            conditions.add('Outcome_Class__c = :outcomeFilter');
        }

        if (String.isNotBlank(searchPattern)) {
            conditions.add('(Account__r.Name LIKE :searchPattern OR SAP_Business_Partner_ID__c LIKE :searchPattern OR Name LIKE :searchPattern)');
        }

        if (conditions.isEmpty()) {
            query += 'Id != null ';
        } else {
            query += String.join(conditions, ' AND ');
        }

        query += ' ORDER BY CreatedDate DESC LIMIT :lim';

        return Database.query(query);
    }

    @AuraEnabled
    public static Integer triggerRecovery() {
        return SAPIntegrationRecoveryService.reconcileStaleLocks();
    }

    @AuraEnabled
    public static Integer triggerRetries() {
        return SAPIntegrationRetryService.processEligibleRetries();
    }

    @AuraEnabled
    public static SAPIntegrationRecoveryService.ReconcileResult reconcileSingleAccount(Id accountId) {
        return SAPIntegrationRecoveryService.reconcileAccount(accountId);
    }
}

