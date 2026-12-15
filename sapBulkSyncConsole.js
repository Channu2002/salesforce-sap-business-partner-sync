import { LightningElement, track, wire } from 'lwc';
import getAccountsForBulkSync from '@salesforce/apex/SAPBulkSyncController.getAccountsForBulkSync';
import submitBulkSync from '@salesforce/apex/SAPBulkSyncController.submitBulkSync';
import getBulkJobStatus from '@salesforce/apex/SAPBulkSyncController.getBulkJobStatus';
import getRecentBulkJobs from '@salesforce/apex/SAPBulkSyncController.getRecentBulkJobs';
import cancelBulkJob from '@salesforce/apex/SAPBulkSyncController.cancelBulkJob';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

const ACCOUNT_COLUMNS = [
    {
        label: 'Account Name',
        fieldName: 'AccountLink',
        type: 'url',
        typeAttributes: { label: { fieldName: 'Name' }, target: '_blank' },
        sortable: true
    },
    { label: 'Sync Status', fieldName: 'SAP_Sync_Status__c', type: 'text', sortable: true },
    { label: 'SAP BP ID', fieldName: 'SAP_Business_Partner_ID__c', type: 'text' },
    { label: 'Industry', fieldName: 'Industry', type: 'text' },
    { label: 'Type', fieldName: 'Type', type: 'text' },
    { label: 'Last Sync Error', fieldName: 'SAP_Last_Sync_Error__c', type: 'text' },
    {
        label: 'Last Modified',
        fieldName: 'LastModifiedDate',
        type: 'date',
        typeAttributes: {
            year: 'numeric',
            month: 'short',
            day: '2-digit',
            hour: '2-digit',
            minute: '2-digit'
        }
    }
];

const HISTORY_COLUMNS = [
    { label: 'Job Number', fieldName: 'Name', type: 'text' },
    { label: 'Status', fieldName: 'Status__c', type: 'text' },
    { label: 'Total', fieldName: 'Total_Records__c', type: 'number' },
    { label: 'Eligible', fieldName: 'Eligible_Records__c', type: 'number' },
    { label: 'Success', fieldName: 'Success_Count__c', type: 'number' },
    { label: 'Failed', fieldName: 'Failed_Count__c', type: 'number' },
    { label: 'Skipped', fieldName: 'Skipped_Count__c', type: 'number' },
    {
        label: 'Started At',
        fieldName: 'Started_At__c',
        type: 'date',
        typeAttributes: {
            year: 'numeric',
            month: 'short',
            day: '2-digit',
            hour: '2-digit',
            minute: '2-digit'
        }
    },
    {
        label: 'Completed At',
        fieldName: 'Completed_At__c',
        type: 'date',
        typeAttributes: {
            year: 'numeric',
            month: 'short',
            day: '2-digit',
            hour: '2-digit',
            minute: '2-digit'
        }
    },
    { label: 'Error Summary', fieldName: 'Error_Summary__c', type: 'text' }
];

export default class SapBulkSyncConsole extends LightningElement {
    @track accounts = [];
    @track recentJobs = [];
    @track selectedRowIds = [];
    @track searchKey = '';
    @track statusFilter = 'Not Synced';

    @track activeJob = null;
    @track isSubmitting = false;
    @track isLoadingAccounts = false;
    @track isLoadingHistory = false;
    @track showConfirmModal = false;

    accountColumns = ACCOUNT_COLUMNS;
    historyColumns = HISTORY_COLUMNS;

    wiredAccountsResult;
    wiredHistoryResult;
    pollInterval = null;

    statusFilterOptions = [
        { label: 'Not Synced (Default)', value: 'Not Synced' },
        { label: 'All Accounts', value: 'ALL' },
        { label: 'Failed', value: 'Failed' },
        { label: 'Requires Review', value: 'Requires Review' },
        { label: 'Synced', value: 'Synced' },
        { label: 'Processing / Queued', value: 'Processing' }
    ];

    @wire(getAccountsForBulkSync, { searchKey: '$searchKey', statusFilter: '$statusFilter', queryLimit: 100 })
    wiredAccounts(result) {
        this.wiredAccountsResult = result;
        const { data, error } = result;
        if (data) {
            this.accounts = data.map(record => ({
                ...record,
                AccountLink: '/' + record.Id
            }));
            this.isLoadingAccounts = false;
        } else if (error) {
            this.isLoadingAccounts = false;
            this.showToast('Error Loading Accounts', error.body ? error.body.message : error.message, 'error');
        }
    }

    @wire(getRecentBulkJobs)
    wiredJobs(result) {
        this.wiredHistoryResult = result;
        const { data, error } = result;
        if (data) {
            this.recentJobs = data;
            this.isLoadingHistory = false;
        } else if (error) {
            this.isLoadingHistory = false;
        }
    }

    disconnectedCallback() {
        this.stopPolling();
    }

    get selectedCount() {
        return this.selectedRowIds.length;
    }

    get hasAccounts() {
        return this.accounts && this.accounts.length > 0;
    }

    get isSyncDisabled() {
        return this.selectedCount === 0 || this.isSubmitting || (this.activeJob && (this.activeJob.Status__c === 'Queued' || this.activeJob.Status__c === 'Processing'));
    }

    get canCancelActiveJob() {
        return this.activeJob && (this.activeJob.Status__c === 'Queued' || this.activeJob.Status__c === 'Processing');
    }

    get jobProgressPercent() {
        if (!this.activeJob || !this.activeJob.Eligible_Records__c || this.activeJob.Eligible_Records__c === 0) {
            return this.activeJob && this.activeJob.Status__c === 'Completed' ? 100 : 0;
        }
        const done = (this.activeJob.Success_Count__c || 0) + (this.activeJob.Failed_Count__c || 0);
        return Math.min(100, Math.round((done / this.activeJob.Eligible_Records__c) * 100));
    }

    get activeJobBadgeClass() {
        if (!this.activeJob) return 'slds-badge';
        const s = this.activeJob.Status__c;
        if (s === 'Completed') return 'slds-badge slds-theme_success';
        if (s === 'Completed with Errors') return 'slds-badge slds-theme_warning';
        if (s === 'Failed') return 'slds-badge slds-theme_error';
        if (s === 'Cancelled') return 'slds-badge slds-theme_offline';
        return 'slds-badge slds-theme_info';
    }

    handleSearchChange(event) {
        this.searchKey = event.target.value;
    }

    handleStatusFilterChange(event) {
        this.statusFilter = event.detail.value;
    }

    handleRowSelection(event) {
        const selectedRows = event.detail.selectedRows;
        this.selectedRowIds = selectedRows.map(row => row.Id);
    }

    handleRefreshAccounts() {
        this.isLoadingAccounts = true;
        refreshApex(this.wiredAccountsResult).finally(() => {
            this.isLoadingAccounts = false;
        });
    }

    handleRefreshHistory() {
        this.isLoadingHistory = true;
        refreshApex(this.wiredHistoryResult).finally(() => {
            this.isLoadingHistory = false;
        });
    }

    handleOpenConfirmModal() {
        if (this.selectedCount > 0) {
            this.showConfirmModal = true;
        }
    }

    handleCloseConfirmModal() {
        this.showConfirmModal = false;
    }

    async handleExecuteBulkSync() {
        this.showConfirmModal = false;
        this.isSubmitting = true;

        try {
            const result = await submitBulkSync({ accountIds: this.selectedRowIds });
            if (result.success) {
                this.showToast('Bulk Sync Submitted', result.message, 'success');
                this.activeJob = {
                    Id: result.bulkJobId,
                    Name: 'Submitting...',
                    Status__c: 'Queued',
                    Total_Records__c: result.totalRecords,
                    Eligible_Records__c: result.eligibleRecords,
                    Success_Count__c: 0,
                    Failed_Count__c: 0,
                    Skipped_Count__c: result.skippedRecords
                };
                this.selectedRowIds = [];
                this.startPolling(result.bulkJobId);
                await refreshApex(this.wiredAccountsResult);
                await refreshApex(this.wiredHistoryResult);
            } else {
                this.showToast('Bulk Submission Notice', result.message, 'warning');
            }
        } catch (err) {
            this.showToast('Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isSubmitting = false;
        }
    }

    async handleCancelActiveJob() {
        if (!this.activeJob || !this.activeJob.Id) return;

        try {
            const success = await cancelBulkJob({ bulkJobId: this.activeJob.Id });
            if (success) {
                this.showToast('Cancelled', 'Bulk sync job cancellation requested.', 'info');
                await this.pollJobStatus(this.activeJob.Id);
            }
        } catch (err) {
            this.showToast('Error', err.body ? err.body.message : err.message, 'error');
        }
    }

    startPolling(jobId) {
        this.stopPolling();
        this.pollInterval = setInterval(async () => {
            await this.pollJobStatus(jobId);
        }, 2500);
    }

    async pollJobStatus(jobId) {
        try {
            const job = await getBulkJobStatus({ bulkJobId: jobId });
            if (job) {
                this.activeJob = job;
                if (job.Status__c !== 'Queued' && job.Status__c !== 'Processing') {
                    this.stopPolling();
                    refreshApex(this.wiredAccountsResult);
                    refreshApex(this.wiredHistoryResult);
                    this.showToast(
                        'Job ' + job.Status__c,
                        `Processed: ${job.Eligible_Records__c || 0} (Success: ${job.Success_Count__c || 0}, Failed: ${job.Failed_Count__c || 0})`,
                        job.Status__c === 'Completed' ? 'success' : 'warning'
                    );
                }
            }
        } catch (e) {
            this.stopPolling();
        }
    }

    stopPolling() {
        if (this.pollInterval) {
            clearInterval(this.pollInterval);
            this.pollInterval = null;
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}

