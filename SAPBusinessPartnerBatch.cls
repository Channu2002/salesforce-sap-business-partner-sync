public with sharing class SAPBusinessPartnerBatch implements Database.Batchable<sObject>, Database.AllowsCallouts, Database.Stateful {

    private Id bulkJobId;
    private String dispatchToken;

    public SAPBusinessPartnerBatch(Id bulkJobId, String dispatchToken) {
        this.bulkJobId = bulkJobId;
        this.dispatchToken = dispatchToken;
    }

    public Database.QueryLocator start(Database.BatchableContext bc) {
        if (this.bulkJobId != null && bc != null) {
            update new SAP_Bulk_Job__c(
                Id = this.bulkJobId,
                Batch_Job_ID__c = String.valueOf(bc.getJobId()),
                Status__c = 'Processing',
                Started_At__c = System.now()
            );
        }

        return Database.getQueryLocator([
            SELECT Id, Status__c, Dispatch_Token__c, Bulk_Job__c
            FROM SAP_Integration_Log__c
            WHERE Bulk_Job__c = :this.bulkJobId
              AND Status__c IN ('Queued', 'Processing')
            ORDER BY Name ASC
        ]);
    }

    public void execute(Database.BatchableContext bc, List<SAP_Integration_Log__c> scope) {
        if (scope == null || scope.isEmpty()) {
            return;
        }

        // 1. Check if user/admin requested job cancellation
        SAP_Bulk_Job__c job = [
            SELECT Id, Cancel_Requested__c 
            FROM SAP_Bulk_Job__c 
            WHERE Id = :this.bulkJobId 
            LIMIT 1
        ];

        if (job.Cancel_Requested__c == true) {
            List<SAP_Integration_Log__c> cancelledLogs = new List<SAP_Integration_Log__c>();
            for (SAP_Integration_Log__c log : scope) {
                log.Status__c = 'Cancelled';
                cancelledLogs.add(log);
            }
            update cancelledLogs;
            return;
        }

        // 2. Extract log IDs without performing DML before callouts
        List<Id> logIds = new List<Id>();
        for (SAP_Integration_Log__c log : scope) {
            logIds.add(log.Id);
        }

        // 3. Delegate to the single shared integration engine (Engine executes callouts first, DML last)
        SAPIntegrationEngine.process(logIds, this.dispatchToken, String.valueOf(bc.getJobId()));
    }

    public void finish(Database.BatchableContext bc) {
        if (this.bulkJobId == null) {
            return;
        }

        Integer successCount = [
            SELECT count() 
            FROM SAP_Integration_Log__c 
            WHERE Bulk_Job__c = :this.bulkJobId AND Status__c = 'Synced'
        ];
        Integer failedCount = [
            SELECT count() 
            FROM SAP_Integration_Log__c 
            WHERE Bulk_Job__c = :this.bulkJobId AND Status__c IN ('Failed', 'Requires Review')
        ];
        Integer cancelledCount = [
            SELECT count() 
            FROM SAP_Integration_Log__c 
            WHERE Bulk_Job__c = :this.bulkJobId AND Status__c = 'Cancelled'
        ];

        String finalStatus = 'Completed';
        if (cancelledCount > 0 && successCount == 0 && failedCount == 0) {
            finalStatus = 'Cancelled';
        } else if (failedCount > 0) {
            finalStatus = 'Completed with Errors';
        }

        String errorSummary = null;
        if (failedCount > 0) {
            List<SAP_Integration_Log__c> sampleErrors = [
                SELECT Error_Message__c
                FROM SAP_Integration_Log__c
                WHERE Bulk_Job__c = :this.bulkJobId AND Status__c IN ('Failed', 'Requires Review')
                LIMIT 5
            ];
            List<String> errMsgs = new List<String>();
            for (SAP_Integration_Log__c errLog : sampleErrors) {
                if (String.isNotBlank(errLog.Error_Message__c)) {
                    errMsgs.add(errLog.Error_Message__c);
                }
            }
            if (!errMsgs.isEmpty()) {
                errorSummary = String.join(errMsgs, ' | ');
                if (errorSummary.length() > 255) {
                    errorSummary = errorSummary.substring(0, 252) + '...';
                }
            }
        }

        update new SAP_Bulk_Job__c(
            Id = this.bulkJobId,
            Status__c = finalStatus,
            Success_Count__c = successCount,
            Failed_Count__c = failedCount,
            Error_Summary__c = errorSummary,
            Completed_At__c = System.now()
        );
    }
}
