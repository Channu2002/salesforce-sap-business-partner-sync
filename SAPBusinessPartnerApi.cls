public with sharing class SAPBusinessPartnerApi {

    public class ApiResult {
        public Integer statusCode;
        public String responseBody;
        public Boolean success;
        public String businessPartnerId;
        public String errorMessage;
        public String errorCode;
        public Long durationMs;
    }

    public static ApiResult sendCreateRequest(String payload) {
        ApiResult result = new ApiResult();
        Long startTime = System.currentTimeMillis();

        try {
            HttpRequest request = new HttpRequest();
            request.setEndpoint(
                'callout:SAP_BusinessPartner_Sandbox' +
                '/sap/opu/odata/sap/API_BUSINESS_PARTNER/A_BusinessPartner'
            );
            request.setMethod('POST');
            request.setHeader('Content-Type', 'application/json');
            request.setHeader('Accept', 'application/json');
            request.setTimeout(120000);
            request.setBody(payload);

            Http http = new Http();
            HttpResponse response = http.send(request);

            result.durationMs = System.currentTimeMillis() - startTime;
            result.statusCode = response.getStatusCode();
            result.responseBody = response.getBody();
            result.success = (result.statusCode >= 200 && result.statusCode < 300);

            if (result.success && String.isNotBlank(result.responseBody)) {
                Map<String, Object> root = (Map<String, Object>) JSON.deserializeUntyped(result.responseBody);
                Map<String, Object> d = (Map<String, Object>) root.get('d');
                if (d != null && d.containsKey('BusinessPartner')) {
                    result.businessPartnerId = String.valueOf(d.get('BusinessPartner'));
                }
            } else if (!result.success) {
                result.errorMessage = 'HTTP ' + result.statusCode + ': ' + result.responseBody;
            }
        } catch (Exception e) {
            result.durationMs = System.currentTimeMillis() - startTime;
            result.success = false;
            result.errorMessage = e.getMessage();
        }

        return result;
    }

    public static ApiResult lookupByExternalReference(String externalReference) {
        ApiResult result = new ApiResult();
        Long startTime = System.currentTimeMillis();

        try {
            HttpRequest request = new HttpRequest();
            // Encodes the query parameter safely
            String queryParam = EncodingUtil.urlEncode('SearchTerm1 eq \'' + externalReference + '\'', 'UTF-8');
            request.setEndpoint(
                'callout:SAP_BusinessPartner_Sandbox' +
                '/sap/opu/odata/sap/API_BUSINESS_PARTNER/A_BusinessPartner?$filter=' + queryParam + '&$top=1'
            );
            request.setMethod('GET');
            request.setHeader('Accept', 'application/json');
            request.setTimeout(60000);

            Http http = new Http();
            HttpResponse response = http.send(request);

            result.durationMs = System.currentTimeMillis() - startTime;
            result.statusCode = response.getStatusCode();
            result.responseBody = response.getBody();
            result.success = (result.statusCode >= 200 && result.statusCode < 300);

            if (result.success && String.isNotBlank(result.responseBody)) {
                Map<String, Object> root = (Map<String, Object>) JSON.deserializeUntyped(result.responseBody);
                Map<String, Object> d = (Map<String, Object>) root.get('d');
                if (d != null && d.containsKey('results')) {
                    List<Object> results = (List<Object>) d.get('results');
                    if (!results.isEmpty()) {
                        Map<String, Object> bp = (Map<String, Object>) results[0];
                        result.businessPartnerId = String.valueOf(bp.get('BusinessPartner'));
                    }
                }
            } else if (!result.success) {
                result.errorMessage = 'Lookup failed: HTTP ' + result.statusCode + ': ' + result.responseBody;
            }
        } catch (Exception e) {
            result.durationMs = System.currentTimeMillis() - startTime;
            result.success = false;
            result.errorMessage = e.getMessage();
        }

        return result;
    }
}
