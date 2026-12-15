public with sharing class SAPIntegrationScheduler implements Schedulable {

    public void execute(SchedulableContext sc) {
        runTasks();
    }

    public static void runTasks() {
        SAPIntegrationRecoveryService.reconcileStaleLocks();
        SAPIntegrationRetryService.processEligibleRetries();
    }

    public static String scheduleHourly() {
        return System.schedule('SAP Integration Health & Retry Scheduler', '0 0 * * * ?', new SAPIntegrationScheduler());
    }

    public static String scheduleEvery15Minutes() {
        return System.schedule('SAP Integration Health & Retry (15m)', '0 15,30,45,0 * * * ?', new SAPIntegrationScheduler());
    }
}

