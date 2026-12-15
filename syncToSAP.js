import { LightningElement, api, wire, track } from 'lwc';
import getAccountSyncStatus from '@salesforce/apex/SAPBusinessPartnerController.getAccountSyncStatus';
import triggerSync from '@salesforce/apex/SAPBusinessPartnerController.triggerSync';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

export default class SyncToSAP extends LightningElement {
    @api recordId;
    @track syncStatus = {};
    @track isLoading = false;
    @track showConfirmModal = false;

    wiredSyncResult;
    pollInterval;

    @wire(getAccountSyncStatus, { accountId: '$recordId' })
    wiredStatus(result) {
        this.wiredSyncResult = result;
        const { data, error } = result;
        if (data) {
            this.syncStatus = data;
            if (this.syncStatus.isProcessing) {
                this.startPolling();
            } else {
                this.stopPolling();
            }
        } else if (error) {
            this.stopPolling();
        }
    }

    disconnectedCallback() {
        this.stopPolling();
    }

    get displayStatus() {
        return this.syncStatus && this.syncStatus.status ? this.syncStatus.status : 'Not Synced';
    }

    get hasBusinessPartnerId() {
        return !!(this.syncStatus && this.syncStatus.businessPartnerId);
    }

    get isProcessing() {
        return !!(this.syncStatus && this.syncStatus.isProcessing);
    }

    get isSynced() {
        return this.syncStatus && this.syncStatus.status === 'Synced';
    }

    get canSync() {
        return !!(this.syncStatus && this.syncStatus.canSync);
    }

    get canRetry() {
        return !!(this.syncStatus && this.syncStatus.canRetry);
    }

    get hasError() {
        return !!(this.syncStatus && this.syncStatus.lastError);
    }

    get statusBadgeClass() {
        const s = this.displayStatus;
        if (s === 'Synced') {
            return 'slds-badge slds-theme_success';
        } else if (s === 'Failed') {
            return 'slds-badge slds-theme_error';
        } else if (s === 'Processing' || s === 'Queued') {
            return 'slds-badge slds-theme_info';
        } else if (s === 'Retry Pending' || s === 'Requires Review') {
            return 'slds-badge slds-theme_warning';
        }
        return 'slds-badge';
    }

    handleOpenConfirm() {
        this.showConfirmModal = true;
    }

    handleCloseConfirm() {
        this.showConfirmModal = false;
    }

    async handleExecuteSync() {
        this.showConfirmModal = false;
        this.isLoading = true;

        try {
            const result = await triggerSync({ accountId: this.recordId });
            if (result.success) {
                this.showToast('Queued', result.message, 'success');
                await refreshApex(this.wiredSyncResult);
                this.startPolling();
            } else {
                this.showToast('Validation Failed', result.message, 'warning');
            }
        } catch (error) {
            this.showToast('Error', error.body ? error.body.message : error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    startPolling() {
        if (!this.pollInterval) {
            this.pollInterval = setInterval(() => {
                refreshApex(this.wiredSyncResult);
            }, 3000);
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

