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
 * The @isTest class annotation indicates this class only contains test
 * methods. Classes defined with the @isTest annotation do not count against
 * the org size limit for all Apex scripts.
 *
 * See the Apex Language Reference for more information about Testing and Code Coverage.
 */
@IsTest
private class OrderPageControllerTest {
    @TestSetup
    static void setupData() {
        Id stdPbId = Test.getStandardPricebookId();

        Account acc = new Account(Name = 'Order Controller Test Account');
        insert acc;

        Pricebook2 customPb = new Pricebook2(Name = 'Custom Test Pricebook', IsActive = true);
        insert customPb;

        // 5 active products (including one with null Family) + 1 inactive product + 1 product for inactive PBE
        List<Product2> products = new List<Product2>{
            new Product2(Name = 'Alpha Hardware', ProductCode = 'HW-01', Family = 'Hardware', IsActive = true),
            new Product2(Name = 'Beta Software', ProductCode = 'SW-01', Family = 'Software', IsActive = true),
            new Product2(Name = 'Gamma Services', ProductCode = 'SV-01', Family = 'Services', IsActive = true),
            new Product2(Name = 'Delta Uncategorized', ProductCode = 'UN-01', Family = null, IsActive = true),
            new Product2(Name = 'Epsilon Accessory', ProductCode = 'AC-01', Family = 'Accessories', IsActive = true),
            new Product2(Name = 'Inactive Product', ProductCode = 'IN-01', Family = 'Hardware', IsActive = false),
            new Product2(Name = 'Active Product Inactive PBE', ProductCode = 'IP-01', Family = 'Hardware', IsActive = true)
        };
        insert products;

        List<PricebookEntry> standardPbes = new List<PricebookEntry>{
            new PricebookEntry(Pricebook2Id = stdPbId, Product2Id = products[0].Id, UnitPrice = 10.10, IsActive = true),
            new PricebookEntry(Pricebook2Id = stdPbId, Product2Id = products[1].Id, UnitPrice = 20.20, IsActive = true),
            new PricebookEntry(Pricebook2Id = stdPbId, Product2Id = products[2].Id, UnitPrice = 30.30, IsActive = true),
            new PricebookEntry(Pricebook2Id = stdPbId, Product2Id = products[3].Id, UnitPrice = 40.40, IsActive = true),
            new PricebookEntry(Pricebook2Id = stdPbId, Product2Id = products[4].Id, UnitPrice = 50.50, IsActive = true),
            // Active PBE pointing to an inactive Product2 (must be excluded)
            new PricebookEntry(Pricebook2Id = stdPbId, Product2Id = products[5].Id, UnitPrice = 60.00, IsActive = true),
            // Inactive PBE pointing to an active Product2 (must be excluded)
            new PricebookEntry(Pricebook2Id = stdPbId, Product2Id = products[6].Id, UnitPrice = 70.00, IsActive = false)
        };
        insert standardPbes;

        // Custom Pricebook entry (must never leak into Standard catalog)
        insert new PricebookEntry(
            Pricebook2Id = customPb.Id,
            Product2Id = products[0].Id,
            UnitPrice = 99.99,
            IsActive = true
        );

        Order standardDraftOrder = new Order(
            AccountId = acc.Id,
            EffectiveDate = Date.today(),
            Status = 'Draft',
            Pricebook2Id = stdPbId,
            Name = 'Standard Draft Order'
        );
        Order emptyNoPbOrder = new Order(
            AccountId = acc.Id,
            EffectiveDate = Date.today(),
            Status = 'Draft',
            Name = 'Empty Order No Pricebook'
        );
        Order customPbOrder = new Order(
            AccountId = acc.Id,
            EffectiveDate = Date.today(),
            Status = 'Draft',
            Pricebook2Id = customPb.Id,
            Name = 'Custom Pricebook Order'
        );
        Order activatedOrder = new Order(
            AccountId = acc.Id,
            EffectiveDate = Date.today(),
            Status = 'Draft',
            Pricebook2Id = stdPbId,
            Name = 'Activated Test Order'
        );
        insert new List<Order>{ standardDraftOrder, emptyNoPbOrder, customPbOrder, activatedOrder };

        // Salesforce requires at least one OrderItem before activating an Order
        insert new OrderItem(
            OrderId = activatedOrder.Id,
            PricebookEntryId = standardPbes[0].Id,
            Quantity = 2,
            UnitPrice = 10.10
        );
        update new Order(Id = activatedOrder.Id, Status = OrderService.STATUS_ACTIVATED);
    }

    @IsTest
    static void testGetAvailableProductsKeysetPaginationAndFiltering() {
        Order draftOrd = [SELECT Id FROM Order WHERE Name = 'Standard Draft Order' LIMIT 1];

        Test.startTest();
        OrderDTO.ProductPageResult page1 = OrderPageController.getAvailableProducts(draftOrd.Id, null, 2);
        OrderDTO.ProductPageResult page2 = OrderPageController.getAvailableProducts(
            draftOrd.Id,
            page1.lastPricebookEntryId,
            2
        );
        OrderDTO.ProductPageResult page3 = OrderPageController.getAvailableProducts(
            draftOrd.Id,
            page2.lastPricebookEntryId,
            2
        );
        // Verify default/clamped pageSize & null orderId fallback
        OrderDTO.ProductPageResult defaultPage = OrderPageController.getAvailableProducts(null, null, null);
        OrderDTO.ProductPageResult clampedPage = OrderPageController.getAvailableProducts(draftOrd.Id, null, 500);
        Test.stopTest();

        Assert.areEqual(2, page1.products.size(), 'Page 1 should return 2 products.');
        Assert.isTrue(page1.hasMore, 'Page 1 should indicate more records exist.');
        Assert.isNotNull(page1.lastPricebookEntryId);

        Assert.areEqual(2, page2.products.size(), 'Page 2 should return 2 products.');
        Assert.isTrue(page2.hasMore, 'Page 2 should indicate more records exist.');

        Assert.areEqual(1, page3.products.size(), 'Page 3 should return the final 1 active product.');
        Assert.isFalse(page3.hasMore, 'Page 3 should indicate no more records exist.');

        // Collect all paginated IDs and names to verify no duplicates and strict active/standard filtering
        Set<Id> seenIds = new Set<Id>();
        Set<String> seenNames = new Set<String>();
        List<OrderDTO.ProductEntry> allEntries = new List<OrderDTO.ProductEntry>();
        allEntries.addAll(page1.products);
        allEntries.addAll(page2.products);
        allEntries.addAll(page3.products);

        for (OrderDTO.ProductEntry entry : allEntries) {
            Assert.isFalse(seenIds.contains(entry.pricebookEntryId), 'Duplicate PBE returned across pages.');
            seenIds.add(entry.pricebookEntryId);
            seenNames.add(entry.name);
        }

        Assert.areEqual(5, seenIds.size(), 'Only the 5 active Standard Pricebook products should load.');
        Assert.isFalse(seenNames.contains('Inactive Product'), 'Inactive Product2 must be excluded.');
        Assert.isFalse(seenNames.contains('Active Product Inactive PBE'), 'Inactive PBE must be excluded.');

        Assert.areEqual(5, defaultPage.products.size(), 'Null pageSize should fall back cleanly.');
        Assert.areEqual(5, clampedPage.products.size(), 'Oversized pageSize should clamp cleanly.');
    }

    @IsTest
    static void testGetOrderContextAllOrderStates() {
        Map<String, Order> ordersByName = new Map<String, Order>();
        for (Order ord : [SELECT Id, Name FROM Order]) {
            ordersByName.put(ord.Name, ord);
        }

        Test.startTest();
        OrderDTO.OrderContext stdCtx = OrderPageController.getOrderContext(
            ordersByName.get('Standard Draft Order').Id
        );
        OrderDTO.OrderContext emptyCtx = OrderPageController.getOrderContext(
            ordersByName.get('Empty Order No Pricebook').Id
        );
        OrderDTO.OrderContext customPbCtx = OrderPageController.getOrderContext(
            ordersByName.get('Custom Pricebook Order').Id
        );
        OrderDTO.OrderContext lockedCtx = OrderPageController.getOrderContext(
            ordersByName.get('Activated Test Order').Id
        );
        Test.stopTest();

        Assert.isFalse(stdCtx.isLocked);
        Assert.isFalse(stdCtx.usesNonStandardPricebook);
        Assert.areEqual('Order Controller Test Account', stdCtx.accountName);
        Assert.areEqual(0, stdCtx.items.size());

        Assert.isNull(emptyCtx.pricebook2Id);
        Assert.isFalse(emptyCtx.usesNonStandardPricebook);

        Assert.isTrue(customPbCtx.usesNonStandardPricebook, 'Custom PB order must flag usesNonStandardPricebook.');

        Assert.isTrue(lockedCtx.isLocked, 'Activated order must flag isLocked.');
        Assert.areEqual(1, lockedCtx.items.size());
        Assert.areEqual('Alpha Hardware', lockedCtx.items[0].productName);
        Assert.areEqual('Hardware', lockedCtx.items[0].productFamily);
        Assert.areEqual(2, lockedCtx.items[0].quantity);
        Assert.areEqual(10.10, lockedCtx.items[0].unitPrice);
        Assert.areEqual(10.10, lockedCtx.items[0].listPrice);
        Assert.areEqual(20.20, lockedCtx.items[0].totalPrice);
    }

    @IsTest
    static void testAddIncrementDecrementAndRemoveLifecycle() {
        Id stdPbId = Test.getStandardPricebookId();
        Order emptyOrd = [SELECT Id FROM Order WHERE Name = 'Empty Order No Pricebook' LIMIT 1];
        List<PricebookEntry> activePbes = [
            SELECT Id, Product2.Name
            FROM PricebookEntry
            WHERE Pricebook2Id = :stdPbId AND IsActive = true AND Product2.IsActive = true
            ORDER BY Product2.Name ASC
        ];
        Id firstPbeId = activePbes[0].Id;
        Id secondPbeId = activePbes[1].Id;

        Test.startTest();
        // 1. First add on empty order auto-assigns Standard Pricebook
        OrderDTO.OrderContext ctx1 = OrderPageController.addProductToOrder(emptyOrd.Id, firstPbeId);
        Assert.areEqual(stdPbId, ctx1.pricebook2Id, 'Standard Pricebook should be auto-assigned.');
        Assert.areEqual(1, ctx1.items.size());
        Assert.areEqual(1, ctx1.items[0].quantity);

        // 2. Second add of same product increments quantity instead of creating duplicate row
        OrderDTO.OrderContext ctx2 = OrderPageController.addProductToOrder(emptyOrd.Id, firstPbeId);
        Assert.areEqual(1, ctx2.items.size(), 'Should update existing OrderItem instead of inserting duplicate.');
        Assert.areEqual(2, ctx2.items[0].quantity);

        // 3. Decrement from 2 -> 1
        Id firstItemId = ctx2.items[0].orderItemId;
        OrderDTO.OrderContext ctx3 = OrderPageController.decrementOrderItem(emptyOrd.Id, firstItemId);
        Assert.areEqual(1, ctx3.items.size());
        Assert.areEqual(1, ctx3.items[0].quantity);

        // 4. Decrement from 1 -> deletes OrderItem
        OrderDTO.OrderContext ctx4 = OrderPageController.decrementOrderItem(emptyOrd.Id, firstItemId);
        Assert.areEqual(0, ctx4.items.size(), 'Decrementing quantity 1 must delete the OrderItem.');

        // 5. Add two distinct products, then remove one directly
        OrderPageController.addProductToOrder(emptyOrd.Id, firstPbeId);
        OrderDTO.OrderContext ctx5 = OrderPageController.addProductToOrder(emptyOrd.Id, secondPbeId);
        Assert.areEqual(2, ctx5.items.size());

        OrderDTO.OrderContext ctx6 = OrderPageController.removeOrderItem(emptyOrd.Id, ctx5.items[0].orderItemId);
        Assert.areEqual(1, ctx6.items.size(), 'Removing an item should leave only the remaining line.');
        Test.stopTest();
    }

    @IsTest
    static void testAddProductNegativeGuards() {
        Id stdPbId = Test.getStandardPricebookId();
        Map<String, Order> ordersByName = new Map<String, Order>();
        for (Order ord : [SELECT Id, Name FROM Order]) {
            ordersByName.put(ord.Name, ord);
        }

        PricebookEntry activePbe = [
            SELECT Id
            FROM PricebookEntry
            WHERE Pricebook2Id = :stdPbId AND Product2.Name = 'Alpha Hardware'
            LIMIT 1
        ];
        PricebookEntry inactiveProductPbe = [
            SELECT Id
            FROM PricebookEntry
            WHERE Pricebook2Id = :stdPbId AND Product2.Name = 'Inactive Product'
            LIMIT 1
        ];
        PricebookEntry inactivePbe = [
            SELECT Id
            FROM PricebookEntry
            WHERE Pricebook2Id = :stdPbId AND Product2.Name = 'Active Product Inactive PBE'
            LIMIT 1
        ];

        Test.startTest();
        // 1. Non-standard Pricebook order
        assertThrowsAuraException(
            'Non-standard Pricebook',
            ordersByName.get('Custom Pricebook Order').Id,
            activePbe.Id,
            'ADD'
        );

        // 2. Inactive Product2
        assertThrowsAuraException(
            'Inactive Product2',
            ordersByName.get('Standard Draft Order').Id,
            inactiveProductPbe.Id,
            'ADD'
        );

        // 3. Inactive PricebookEntry
        assertThrowsAuraException(
            'Inactive PBE',
            ordersByName.get('Standard Draft Order').Id,
            inactivePbe.Id,
            'ADD'
        );

        // 4. Activated (locked) Order
        assertThrowsAuraException(
            'Locked Order Add',
            ordersByName.get('Activated Test Order').Id,
            activePbe.Id,
            'ADD'
        );
        Test.stopTest();
    }

    @IsTest
    static void testDecrementAndRemoveNegativeGuards() {
        Order draftOrd = [SELECT Id FROM Order WHERE Name = 'Standard Draft Order' LIMIT 1];
        Order activatedOrd = [SELECT Id FROM Order WHERE Name = 'Activated Test Order' LIMIT 1];
        OrderItem activatedItem = [SELECT Id FROM OrderItem WHERE OrderId = :activatedOrd.Id LIMIT 1];

        Test.startTest();
        // 1. Decrement & Remove on Activated (locked) Order
        assertThrowsAuraException('Locked Decrement', activatedOrd.Id, activatedItem.Id, 'DECREMENT');
        assertThrowsAuraException('Locked Remove', activatedOrd.Id, activatedItem.Id, 'REMOVE');

        // 2. Item not belonging to the target Draft Order
        assertThrowsAuraException('Mismatched OrderItem Decrement', draftOrd.Id, activatedItem.Id, 'DECREMENT');
        assertThrowsAuraException('Mismatched OrderItem Remove', draftOrd.Id, activatedItem.Id, 'REMOVE');
        Test.stopTest();
    }

    @IsTest
    static void testNullAndNotFoundArgumentsThrowAuraHandledException() {
        Account acc = [SELECT Id FROM Account LIMIT 1];
        PricebookEntry activePbe = [
            SELECT Id
            FROM PricebookEntry
            WHERE Pricebook2Id = :Test.getStandardPricebookId() AND IsActive = true AND Product2.IsActive = true
            LIMIT 1
        ];
        OrderItem anyItem = [SELECT Id FROM OrderItem LIMIT 1];

        Test.startTest();
        // Null IDs
        assertThrowsAuraException('Null Context', null, null, 'CONTEXT');
        assertThrowsAuraException('Null Add', null, null, 'ADD');
        assertThrowsAuraException('Null Decrement', null, null, 'DECREMENT');
        assertThrowsAuraException('Null Remove', null, null, 'REMOVE');

        // Non-existent Order IDs (using Account Id as invalid Order Id)
        assertThrowsAuraException('Missing Order Context', acc.Id, null, 'CONTEXT');
        assertThrowsAuraException('Missing Order Add', acc.Id, activePbe.Id, 'ADD');
        assertThrowsAuraException('Missing Order Decrement', acc.Id, anyItem.Id, 'DECREMENT');
        assertThrowsAuraException('Missing Order Remove', acc.Id, anyItem.Id, 'REMOVE');
        Test.stopTest();
    }

    private static void assertThrowsAuraException(String label, Id orderId, Id secondId, String action) {
        Boolean threw = false;
        try {
            if (action == 'CONTEXT') {
                OrderPageController.getOrderContext(orderId);
            } else if (action == 'ADD') {
                OrderPageController.addProductToOrder(orderId, secondId);
            } else if (action == 'DECREMENT') {
                OrderPageController.decrementOrderItem(orderId, secondId);
            } else if (action == 'REMOVE') {
                OrderPageController.removeOrderItem(orderId, secondId);
            }
        } catch (AuraHandledException ex) {
            threw = true;
            Assert.isTrue(String.isNotBlank(ex.getMessage()), label + ': Expected non-blank error message.');
        }
        Assert.isTrue(threw, label + ': Expected AuraHandledException to be thrown.');
    }
}