public with sharing class SAPBusinessPartnerQueueable implements Queueable, Database.AllowsCallouts {

    private Id logId;
    private String dispatchToken;

    public SAPBusinessPartnerQueueable(Id logId, String dispatchToken) {
        this.logId = logId;
        this.dispatchToken = dispatchToken;
    }

    public void execute(QueueableContext context) {
        String asyncJobId = (context != null && context.getJobId() != null) ? String.valueOf(context.getJobId()) : null;
        SAPIntegrationEngine.process(new List<Id>{ this.logId }, this.dispatchToken, asyncJobId);
    }
}
