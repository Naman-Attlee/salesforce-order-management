public with sharing class OrderSelector {
    @TestVisible
    private static Id cachedStandardPricebookId;

    public static Boolean isMultiCurrencyOrg() {
        return UserInfo.isMultiCurrencyOrganization();
    }

    public static Id getStandardPricebookId() {
        if (cachedStandardPricebookId != null) {
            return cachedStandardPricebookId;
        }
        if (Test.isRunningTest()) {
            cachedStandardPricebookId = Test.getStandardPricebookId();
            return cachedStandardPricebookId;
        }
        List<Pricebook2> pbs = [
            SELECT Id
            FROM Pricebook2
            WHERE IsStandard = true
            WITH USER_MODE
            LIMIT 1
        ];
        if (pbs.isEmpty()) {
            throw new OrderService.OrderServiceException('Standard Pricebook could not be found or accessed.');
        }
        cachedStandardPricebookId = pbs[0].Id;
        return cachedStandardPricebookId;
    }

    public static Order getOrderWithItemsById(Id orderId) {
        List<String> fields = buildOrderHeaderFields();
        String soql = 'SELECT ' + String.join(fields, ', ')
            + ', (SELECT Id, OrderId, PricebookEntryId, PricebookEntry.UnitPrice,'
            + ' PricebookEntry.Product2Id, PricebookEntry.Product2.Name,'
            + ' PricebookEntry.Product2.Family, UnitPrice, Quantity'
            + ' FROM OrderItems'
            + ' ORDER BY PricebookEntry.Product2.Name ASC, CreatedDate ASC)'
            + ' FROM Order WHERE Id = :orderId LIMIT 1';

        Map<String, Object> binds = new Map<String, Object>{ 'orderId' => orderId };
        List<Order> orders = (List<Order>) Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE);
        return orders.isEmpty() ? null : orders[0];
    }

    public static Order getOrderForUpdate(Id orderId) {
        List<String> fields = buildOrderHeaderFields();
        String soql = 'SELECT ' + String.join(fields, ', ')
            + ' FROM Order WHERE Id = :orderId LIMIT 1 FOR UPDATE';

        Map<String, Object> binds = new Map<String, Object>{ 'orderId' => orderId };
        List<Order> orders = (List<Order>) Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE);
        return orders.isEmpty() ? null : orders[0];
    }

    public static List<OrderItem> getOrderItemsByOrderId(Id orderId) {
        return [
            SELECT Id,
                   OrderId,
                   PricebookEntryId,
                   PricebookEntry.UnitPrice,
                   PricebookEntry.Product2Id,
                   PricebookEntry.Product2.Name,
                   PricebookEntry.Product2.Family,
                   UnitPrice,
                   Quantity
            FROM OrderItem
            WHERE OrderId = :orderId
            WITH USER_MODE
            ORDER BY PricebookEntry.Product2.Name ASC, CreatedDate ASC
        ];
    }

    public static OrderItem getOrderItemForProduct(Id orderId, Id pricebookEntryId) {
        List<OrderItem> items = [
            SELECT Id, OrderId, PricebookEntryId, Quantity, UnitPrice
            FROM OrderItem
            WHERE OrderId = :orderId
              AND PricebookEntryId = :pricebookEntryId
            WITH USER_MODE
            ORDER BY CreatedDate ASC, Id ASC
            LIMIT 1
        ];
        return items.isEmpty() ? null : items[0];
    }

    public static OrderItem getOrderItemById(Id orderId, Id orderItemId) {
        List<OrderItem> items = [
            SELECT Id, OrderId, Quantity, UnitPrice
            FROM OrderItem
            WHERE Id = :orderItemId
              AND OrderId = :orderId
            WITH USER_MODE
            LIMIT 1
        ];
        return items.isEmpty() ? null : items[0];
    }

    public static PricebookEntry getActiveStandardPricebookEntry(Id pricebookEntryId, Id standardPbId) {
        List<String> fields = new List<String>{
            'Id',
            'Pricebook2Id',
            'Product2Id',
            'UnitPrice',
            'IsActive',
            'Product2.IsActive'
        };
        if (isMultiCurrencyOrg()) {
            fields.add('CurrencyIsoCode');
        }

        String soql = 'SELECT ' + String.join(fields, ', ')
            + ' FROM PricebookEntry'
            + ' WHERE Id = :pricebookEntryId'
            + ' AND Pricebook2Id = :standardPbId'
            + ' AND IsActive = true'
            + ' AND Product2.IsActive = true'
            + ' LIMIT 1';
        Map<String, Object> binds = new Map<String, Object>{
            'pricebookEntryId' => pricebookEntryId,
            'standardPbId' => standardPbId
        };
        List<PricebookEntry> entries = (List<PricebookEntry>) Database.queryWithBinds(
            soql,
            binds,
            AccessLevel.USER_MODE
        );
        return entries.isEmpty() ? null : entries[0];
    }

    public static String getOrderCurrencyIsoCode(Id orderId) {
        if (!isMultiCurrencyOrg() || orderId == null) {
            return UserInfo.getDefaultCurrency();
        }
        String soql = 'SELECT CurrencyIsoCode FROM Order WHERE Id = :orderId LIMIT 1';
        Map<String, Object> binds = new Map<String, Object>{ 'orderId' => orderId };
        List<Order> orders = (List<Order>) Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE);
        return (!orders.isEmpty() && orders[0].get('CurrencyIsoCode') != null)
            ? String.valueOf(orders[0].get('CurrencyIsoCode'))
            : UserInfo.getDefaultCurrency();
    }

    public static List<PricebookEntry> getAvailableProducts(
        Id standardPbId,
        String currencyIsoCode,
        Id lastPbeId,
        Integer queryLimit
    ) {
        List<String> fields = new List<String>{
            'Id',
            'Product2Id',
            'Product2.Name',
            'Product2.Family',
            'UnitPrice'
        };
        if (isMultiCurrencyOrg()) {
            fields.add('CurrencyIsoCode');
        }

        List<String> whereClauses = new List<String>{
            'Pricebook2Id = :standardPbId',
            'IsActive = true',
            'Product2.IsActive = true'
        };

        Map<String, Object> binds = new Map<String, Object>{
            'standardPbId' => standardPbId,
            'queryLimit' => queryLimit
        };

        if (isMultiCurrencyOrg() && String.isNotBlank(currencyIsoCode)) {
            whereClauses.add('CurrencyIsoCode = :currencyIsoCode');
            binds.put('currencyIsoCode', currencyIsoCode);
        }

        if (lastPbeId != null) {
            whereClauses.add('Id > :lastPbeId');
            binds.put('lastPbeId', lastPbeId);
        }

        String soql = 'SELECT ' + String.join(fields, ', ')
            + ' FROM PricebookEntry'
            + ' WHERE ' + String.join(whereClauses, ' AND ')
            + ' ORDER BY Id ASC'
            + ' LIMIT :queryLimit';

        return (List<PricebookEntry>) Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE);
    }

    private static List<String> buildOrderHeaderFields() {
        List<String> fields = new List<String>{
            'Id',
            'OrderNumber',
            'Status',
            'StatusCode',
            'Pricebook2Id',
            'Account.Name'
        };
        if (Schema.sObjectType.Order.fields.Type.isAccessible()) {
            fields.add('Type');
        }
        if (isMultiCurrencyOrg()) {
            fields.add('CurrencyIsoCode');
        }
        return fields;
    }
}