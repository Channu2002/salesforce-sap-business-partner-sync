import { LightningElement, api, wire, track } from 'lwc';
import getIntegrationHistory from '@salesforce/apex/SAPBusinessPartnerController.getIntegrationHistory';
import { refreshApex } from '@salesforce/apex';

const COLUMNS = [
    { label: 'Log Reference', fieldName: 'Name', type: 'text', initialWidth: 130 },
    { label: 'Attempt', fieldName: 'Attempt_Number__c', type: 'number', initialWidth: 90 },
    { label: 'Status', fieldName: 'Status__c', type: 'text', initialWidth: 110 },
    { label: 'Outcome', fieldName: 'Outcome_Class__c', type: 'text', initialWidth: 120 },
    { label: 'HTTP', fieldName: 'HTTP_Status_Code__c', type: 'number', initialWidth: 80 },
    { label: 'Duration (ms)', fieldName: 'SAP_Duration_Ms__c', type: 'number', initialWidth: 120 },
    { 
        label: 'Timestamp', 
        fieldName: 'CreatedDate', 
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

export default class SapIntegrationHistory extends LightningElement {
    @api recordId;
    @track logList = [];
    columns = COLUMNS;
    wiredLogsResult;

    @wire(getIntegrationHistory, { accountId: '$recordId' })
    wiredLogs(result) {
        this.wiredLogsResult = result;
        const { data, error } = result;
        if (data) {
            this.logList = data;
        } else if (error) {
            this.logList = [];
        }
    }

    get hasLogs() {
        return this.logList && this.logList.length > 0;
    }

    @api
    refresh() {
        return refreshApex(this.wiredLogsResult);
    }
}

