import { LightningElement, track, wire } from 'lwc';
import getKPIs from '@salesforce/apex/SAPIntegrationMonitorController.getKPIs';
import getLogs from '@salesforce/apex/SAPIntegrationMonitorController.getLogs';
import triggerRecovery from '@salesforce/apex/SAPIntegrationMonitorController.triggerRecovery';
import triggerRetries from '@salesforce/apex/SAPIntegrationMonitorController.triggerRetries';
import reconcileSingleAccount from '@salesforce/apex/SAPIntegrationMonitorController.reconcileSingleAccount';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

const LOG_COLUMNS = [
    { label: 'Log #', fieldName: 'Name', type: 'text', initialWidth: 120 },
    {
        label: 'Account Name',
        fieldName: 'AccountLink',
        type: 'url',
        typeAttributes: { label: { fieldName: 'AccountName' }, target: '_blank' },
        initialWidth: 200
    },
    { label: 'Status', fieldName: 'Status__c', type: 'text', initialWidth: 120 },
    { label: 'Outcome Class', fieldName: 'Outcome_Class__c', type: 'text', initialWidth: 130 },
    { label: 'SAP BP ID', fieldName: 'SAP_Business_Partner_ID__c', type: 'text', initialWidth: 120 },
    { label: 'HTTP Code', fieldName: 'HTTP_Status_Code__c', type: 'number', initialWidth: 100 },
    { label: 'Duration (ms)', fieldName: 'SAP_Duration_Ms__c', type: 'number', initialWidth: 120 },
    { label: 'Attempt', fieldName: 'Attempt_Number__c', type: 'number', initialWidth: 90 },
    {
        label: 'Timestamp',
        fieldName: 'CreatedDate',
        type: 'date',
        initialWidth: 160,
        typeAttributes: {
            year: 'numeric',
            month: 'short',
            day: '2-digit',
            hour: '2-digit',
            minute: '2-digit'
        }
    },
    { label: 'Error Message', fieldName: 'Error_Message__c', type: 'text' }
];

export default class SapIntegrationMonitor extends LightningElement {
    @track kpis = {
        totalRequests: 0,
        totalSynced: 0,
        totalFailed: 0,
        totalRequiresReview: 0,
        totalInFlight: 0,
        successRate: 0.0,
        avgDurationMs: 0
    };

    @track logs = [];
    @track searchKey = '';
    @track statusFilter = 'ALL';
    @track outcomeFilter = 'ALL';
    @track queryLimit = 50;

    @track isLoadingLogs = false;
    @track isProcessingAction = false;
    @track showReconcileModal = false;
    @track reconcileAccountId = '';

    logColumns = LOG_COLUMNS;

    wiredKPIResult;
    wiredLogsResult;

    statusOptions = [
        { label: 'All Statuses', value: 'ALL' },
        { label: 'Synced', value: 'Synced' },
        { label: 'Failed', value: 'Failed' },
        { label: 'Requires Review', value: 'Requires Review' },
        { label: 'Processing', value: 'Processing' },
        { label: 'Queued', value: 'Queued' }
    ];

    outcomeOptions = [
        { label: 'All Outcomes', value: 'ALL' },
        { label: 'Created (201)', value: 'Created' },
        { label: 'Recovered (Lookup)', value: 'Recovered' },
        { label: 'Rejected (400)', value: 'Rejected' },
        { label: 'Auth Failure (401/403)', value: 'Auth Failure' },
        { label: 'Conflict (Duplicate)', value: 'Conflict' },
        { label: 'Rate Limited (429)', value: 'Rate Limited' },
        { label: 'Transient (5xx)', value: 'Transient' },
        { label: 'Ambiguous / Timeout', value: 'Ambiguous' }
    ];

    limitOptions = [
        { label: '25 Records', value: 25 },
        { label: '50 Records', value: 50 },
        { label: '100 Records', value: 100 }
    ];

    @wire(getKPIs)
    wiredKPIs(result) {
        this.wiredKPIResult = result;
        const { data, error } = result;
        if (data) {
            this.kpis = data;
        }
    }

    @wire(getLogs, {
        statusFilter: '$statusFilter',
        outcomeFilter: '$outcomeFilter',
        searchKey: '$searchKey',
        queryLimit: '$queryLimit'
    })
    wiredLogs(result) {
        this.wiredLogsResult = result;
        const { data, error } = result;
        if (data) {
            this.logs = data.map(log => ({
                ...log,
                AccountName: log.Account__r ? log.Account__r.Name : '—',
                AccountLink: log.Account__c ? '/' + log.Account__c : null
            }));
            this.isLoadingLogs = false;
        } else if (error) {
            this.isLoadingLogs = false;
            this.showToast('Error Loading Logs', error.body ? error.body.message : error.message, 'error');
        }
    }

    get totalErrors() {
        return (this.kpis.totalFailed || 0) + (this.kpis.totalRequiresReview || 0);
    }

    get hasLogs() {
        return this.logs && this.logs.length > 0;
    }

    get isReconcileDisabled() {
        return !this.reconcileAccountId || this.reconcileAccountId.trim().length < 15;
    }

    handleSearchChange(event) {
        this.searchKey = event.target.value;
    }

    handleStatusChange(event) {
        this.statusFilter = event.detail.value;
    }

    handleOutcomeChange(event) {
        this.outcomeFilter = event.detail.value;
    }

    handleLimitChange(event) {
        this.queryLimit = parseInt(event.detail.value, 10);
    }

    async handleRunRecovery() {
        this.isProcessingAction = true;
        try {
            const healedCount = await triggerRecovery();
            this.showToast('Self-Healing Complete', `Reconciled ${healedCount} stuck log/lock records.`, 'success');
            await this.handleRefreshAll();
        } catch (e) {
            this.showToast('Recovery Failed', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isProcessingAction = false;
        }
    }

    async handleProcessRetries() {
        this.isProcessingAction = true;
        try {
            const retriedCount = await triggerRetries();
            this.showToast('Retry Dispatch Complete', `Dispatched ${retriedCount} eligible retry operation(s).`, 'success');
            await this.handleRefreshAll();
        } catch (e) {
            this.showToast('Retry Dispatch Failed', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isProcessingAction = false;
        }
    }

    handleOpenReconcileModal() {
        this.reconcileAccountId = '';
        this.showReconcileModal = true;
    }

    handleCloseReconcileModal() {
        this.showReconcileModal = false;
    }

    handleReconcileIdChange(event) {
        this.reconcileAccountId = event.target.value;
    }

    async handleExecuteReconcileAccount() {
        if (this.isReconcileDisabled) return;
        this.showReconcileModal = false;
        this.isProcessingAction = true;

        try {
            const res = await reconcileSingleAccount({ accountId: this.reconcileAccountId.trim() });
            if (res.success) {
                this.showToast(
                    res.wasFoundInSAP ? 'Reconciled with SAP' : 'Lock Cleared',
                    res.message,
                    res.wasFoundInSAP ? 'success' : 'info'
                );
            } else {
                this.showToast('Reconciliation Notice', res.message, 'warning');
            }
            await this.handleRefreshAll();
        } catch (e) {
            this.showToast('Error', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isProcessingAction = false;
        }
    }

    async handleRefreshAll() {
        this.isLoadingLogs = true;
        await Promise.all([
            refreshApex(this.wiredKPIResult),
            refreshApex(this.wiredLogsResult)
        ]);
        this.isLoadingLogs = false;
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}

