# Salesforce ↔ SAP S/4HANA Business Partner Sync

Enterprise-grade Proof of Concept (POC) integrating **Salesforce Account** records with **SAP S/4HANA Cloud** (OData Business Partner API) using decoupled Apex architecture, Named Credentials, asynchronous processing, and retry/recovery orchestration.

---

##  Architecture

```mermaid
flowchart LR
    UI["syncToSAP / sapBulkSyncConsole (LWC)"] --> Ctrl["SAPBusinessPartnerController / SAPBulkSyncController"]
    Ctrl --> Async["SAPBusinessPartnerQueueable / SAPBusinessPartnerBatch"]
    Async --> Svc["SAPBusinessPartnerService (Validation & Mapping)"]
    Svc --> Api["SAPBusinessPartnerApi (HTTP Callout)"]
    Api --> NC["Named Credential: SAP_BusinessPartner_Sandbox"]
    NC --> SAP["SAP S/4HANA / Beeceptor Mock"]
    Async --> Retry["SAPIntegrationRetryService & RecoveryService"]
    Retry --> Log["SAP_Integration_Log__c & SAP_Bulk_Job__c"]
```

---

##  Key Components

### Data Model
- **`Account` Custom Fields:** `SAP_Business_Partner_ID__c`, `SAP_Sync_Status__c`, `SAP_Last_Sync_Error__c`, `SAP_Last_Sync_At__c`, `SAP_Active_Request_ID__c`
- **Observability Objects:** `SAP_Integration_Log__c`, `SAP_Bulk_Job__c`

### Apex Layer (Separation of Concerns)
- **`SAPBusinessPartnerService.cls`** — Validates Accounts, prevents duplicate BP creation, maps payloads, and updates sync status/error fields.
- **`SAPBusinessPartnerApi.cls`** — Handles HTTP transport via Named Credential (`/sap/opu/odata/...`) and parses `d.BusinessPartner` JSON responses.
- **`SAPBusinessPartnerQueueable.cls` & `SAPBusinessPartnerBatch.cls`** — Asynchronous single-record and bulk sync execution within governor limits.
- **`SAPIntegrationRetryService.cls` & `SAPIntegrationRecoveryService.cls`** — Automated retry/recovery handling for transient callout failures.

### Lightning Web Components (LWC)
- **`syncToSAP`** — Record-page action for single Account sync with loading & feedback states.
- **`sapBulkSyncConsole` / `sapIntegrationMonitor` / `sapIntegrationHistory`** — Bulk orchestration and integration log monitoring.

---

##  Mock Validation (Beeceptor)
Verified end-to-end Salesforce payload generation and JSON response parsing using a Beeceptor mock endpoint returning:
```json
{ "d": { "BusinessPartner": "1000045" } }
```

---

## 🔐 Security Note
All endpoints use **Named Credentials** (`SAP_BusinessPartner_Sandbox`)—zero hardcoded credentials or client data in Apex.
