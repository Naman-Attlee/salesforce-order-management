/**
 * This class contains unit tests for validating the behavior of Apex classes
 * and triggers.
 *
 * Unit tests are class methods that verify whether a particular piece
 * of code is working properly. Unit test methods take no arguments,
 * commit no data to the database, and are flagged with the testMethod
 * keyword in the method definition.
 *
 * All test methods in an org are executed whenever Apex code is deployed
 * to a production org to confirm correctness, ensure code
 * coverage, and prevent regressions. All Apex classes are
 * required to have at least 75% code coverage in order to be deployed
 * to a production org. In addition, all triggers must have some code coverage.
 * 
 * methods. Classes defined with the @isTest annotation do not count against
 * the org size limit for all Apex scripts.
 *
 * See the Apex Language Reference for more information about Testing and Code Coverage.
 */
@IsTest
private class OrderCalloutServiceTest {
    private class SuccessMock implements HttpCalloutMock {
        public HttpRequest capturedRequest;

        public HttpResponse respond(HttpRequest req) {
            this.capturedRequest = req;
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setStatus('OK');
            res.setBody('{"status":"received"}');
            return res;
        }
    }

    private class ErrorMock implements HttpCalloutMock {
        private Integer statusCode;

        public ErrorMock(Integer statusCode) {
            this.statusCode = statusCode;
        }

        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(this.statusCode);
            res.setStatus('Server Error');
            res.setBody('{"error":"downstream failure"}');
            return res;
        }
    }

    private class ExceptionMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            throw new CalloutException('Read timed out');
        }
    }

    @TestSetup
    static void setupData() {
        Id stdPbId = Test.getStandardPricebookId();

        Account acc = new Account(Name = 'Callout Test Account');
        insert acc;

        Product2 prod = new Product2(
            Name = 'Test Software License',
            ProductCode = 'TEST-SW-001',
            Family = 'Software',
            IsActive = true
        );
        insert prod;

        PricebookEntry pbe = new PricebookEntry(
            Pricebook2Id = stdPbId,
            Product2Id = prod.Id,
            UnitPrice = 49.99,
            IsActive = true
        );
        insert pbe;

        Order populatedOrder = new Order(
            AccountId = acc.Id,
            EffectiveDate = Date.today(),
            Status = 'Draft',
            Pricebook2Id = stdPbId,
            Name = 'Populated Draft Order'
        );

        Order emptyOrder = new Order(
            AccountId = acc.Id,
            EffectiveDate = Date.today(),
            Status = 'Draft',
            Pricebook2Id = stdPbId,
            Name = 'Empty Draft Order'
        );

        insert new List<Order>{ populatedOrder, emptyOrder };

        // Intentionally use a discounted OrderItem.UnitPrice to verify payload sends PBE listPrice
        insert new OrderItem(
            OrderId = populatedOrder.Id,
            PricebookEntryId = pbe.Id,
            Quantity = 3,
            UnitPrice = 39.99
        );
    }

    @IsTest
    static void testSendOrderSuccessLocksOrderAndSendsExactPayload() {
        Order ord = [SELECT Id, OrderNumber FROM Order WHERE Name = 'Populated Draft Order' LIMIT 1];
        SuccessMock mock = new SuccessMock();
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        OrderDTO.OrderContext ctx = OrderPageController.sendOrder(ord.Id);
        Test.stopTest();

        // 1. Verify HTTP request details
        Assert.isNotNull(mock.capturedRequest, 'Expected an outbound HTTP request to be sent.');
        Assert.areEqual('POST', mock.capturedRequest.getMethod());
        Assert.areEqual(OrderCalloutService.NAMED_CREDENTIAL_ENDPOINT, mock.capturedRequest.getEndpoint());
        Assert.areEqual('application/json', mock.capturedRequest.getHeader('Content-Type'));
        Assert.areEqual(String.valueOf(ord.Id), mock.capturedRequest.getHeader('Idempotency-Key'));

        // 2. Verify JSON payload schema and listPrice source
        OrderCalloutService.OrderPayload sentPayload = (OrderCalloutService.OrderPayload) JSON.deserialize(
            mock.capturedRequest.getBody(),
            OrderCalloutService.OrderPayload.class
        );
        Assert.areEqual('Callout Test Account', sentPayload.accountName);
        Assert.areEqual(ord.OrderNumber, sentPayload.orderNumber);
        Assert.areEqual('Draft', sentPayload.orderStatus);
        Assert.areEqual(1, sentPayload.orderProducts.size());
        Assert.areEqual('Test Software License', sentPayload.orderProducts[0].productName);
        Assert.areEqual(49.99, sentPayload.orderProducts[0].listPrice, 'Payload must send PricebookEntry list price.');
        Assert.areEqual(3, sentPayload.orderProducts[0].quantity);

        // 3. Verify permanent Order lock in DB and returned DTO
        Order updatedOrd = [SELECT Status, StatusCode FROM Order WHERE Id = :ord.Id];
        Assert.areEqual(OrderService.STATUS_ACTIVATED, updatedOrd.Status);
        Assert.areEqual(OrderService.STATUS_CODE_ACTIVATED, updatedOrd.StatusCode);
        Assert.isTrue(ctx.isLocked, 'Returned OrderContext should reflect locked state.');
    }

    @IsTest
    static void testSendOrderNon2xxLeavesOrderUnlocked() {
        Order ord = [SELECT Id FROM Order WHERE Name = 'Populated Draft Order' LIMIT 1];
        Test.setMock(HttpCalloutMock.class, new ErrorMock(500));

        Boolean threwException = false;
        Test.startTest();
        try {
            OrderPageController.sendOrder(ord.Id);
        } catch (AuraHandledException ex) {
            threwException = true;
        }
        Test.stopTest();

        Assert.isTrue(threwException, 'Expected AuraHandledException on HTTP 500.');
        Order refreshed = [SELECT Status, StatusCode FROM Order WHERE Id = :ord.Id];
        Assert.areEqual('Draft', refreshed.Status, 'Order must remain Draft when API returns non-2xx.');
    }

    @IsTest
    static void testSendOrderCalloutExceptionLeavesOrderUnlocked() {
        Order ord = [SELECT Id FROM Order WHERE Name = 'Populated Draft Order' LIMIT 1];
        Test.setMock(HttpCalloutMock.class, new ExceptionMock());

        Boolean threwException = false;
        Test.startTest();
        try {
            OrderCalloutService.sendOrder(ord.Id);
        } catch (OrderService.OrderServiceException ex) {
            threwException = true;
            Assert.isTrue(ex.getMessage().contains('Failed to reach external order API'));
        }
        Test.stopTest();

        Assert.isTrue(threwException, 'Expected OrderServiceException on CalloutException.');
        Order refreshed = [SELECT Status FROM Order WHERE Id = :ord.Id];
        Assert.areEqual('Draft', refreshed.Status, 'Order must remain Draft on network timeout.');
    }

    @IsTest
    static void testSendOrderRejectsEmptyOrder() {
        Order emptyOrd = [SELECT Id FROM Order WHERE Name = 'Empty Draft Order' LIMIT 1];

        Boolean threwException = false;
        Test.startTest();
        try {
            OrderCalloutService.sendOrder(emptyOrd.Id);
        } catch (OrderService.OrderServiceException ex) {
            threwException = true;
            Assert.isTrue(ex.getMessage().contains('at least one product'));
        }
        Test.stopTest();

        Assert.isTrue(threwException, 'Empty orders must not be sent.');
    }

    @IsTest
    static void testSendOrderRejectsAlreadyActivatedOrder() {
        Order ord = [SELECT Id FROM Order WHERE Name = 'Populated Draft Order' LIMIT 1];
        update new Order(Id = ord.Id, Status = OrderService.STATUS_ACTIVATED);

        Boolean threwException = false;
        Test.startTest();
        try {
            OrderCalloutService.sendOrder(ord.Id);
        } catch (OrderService.OrderServiceException ex) {
            threwException = true;
            Assert.isTrue(ex.getMessage().contains('already been sent'));
        }
        Test.stopTest();

        Assert.isTrue(threwException, 'Already activated orders must block duplicate sends.');
    }

    @IsTest
    static void testSendOrderRejectsNullOrderId() {
        Boolean threwException = false;
        Test.startTest();
        try {
            OrderCalloutService.sendOrder(null);
        } catch (OrderService.OrderServiceException ex) {
            threwException = true;
        }
        Test.stopTest();

        Assert.isTrue(threwException, 'Null Order Id must throw an exception.');
    }
}