public class SAPConnectionTest {
    public static void testConnection() {
        HttpRequest req = new HttpRequest();
        req.setEndpoint(
            'callout:SAP_BusinessPartner_Sandbox' +
            '/sap/opu/odata/sap/API_BUSINESS_PARTNER' +
            '/A_BusinessPartner?$top=1'
        );
      
        req.setMethod('GET');
        req.setHeader('Accept', 'application/json');

        HttpResponse res = new Http().send(req);

        System.debug('HTTP STATUS: ' + res.getStatusCode());
        System.debug('RESPONSE: ' + res.getBody());
       
    }
}