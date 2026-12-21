public with sharing class OrderService {
    public class OrderServiceException extends Exception {}

    public static final String STATUS_CODE_ACTIVATED = 'Activated';
    public static final String STATUS_ACTIVATED = 'Activated';
    private static final Integer DEFAULT_PAGE_SIZE = 25;
    private static final Integer MAX_PAGE_SIZE = 100;

    public static OrderDTO.ProductPageResult getAvailableProducts(
        Id orderId,
        Id lastPbeId,
        Integer pageSize
    ) {
        Integer effectiveSize = (pageSize == null || pageSize <= 0)
            ? DEFAULT_PAGE_SIZE
            : Math.min(pageSize, MAX_PAGE_SIZE);

        Id standardPbId = OrderSelector.getStandardPricebookId();
        String currencyCode = OrderSelector.getOrderCurrencyIsoCode(orderId);

        List<PricebookEntry> rows = OrderSelector.getAvailableProducts(
            standardPbId,
            currencyCode,
            lastPbeId,
            effectiveSize + 1
        );

        OrderDTO.ProductPageResult result = new OrderDTO.ProductPageResult();
        result.currencyIsoCode = currencyCode;

        if (rows.size() > effectiveSize) {
            result.hasMore = true;
            rows.remove(rows.size() - 1);
        }

        for (PricebookEntry pbe : rows) {
            OrderDTO.ProductEntry entry = new OrderDTO.ProductEntry();
            entry.pricebookEntryId = pbe.Id;
            entry.product2Id = pbe.Product2Id;
            entry.name = pbe.Product2.Name;
            entry.productFamily = pbe.Product2.Family;
            entry.listPrice = pbe.UnitPrice;
            entry.currencyIsoCode = currencyCode;
            result.products.add(entry);
        }

        if (!rows.isEmpty()) {
            result.lastPricebookEntryId = rows[rows.size() - 1].Id;
        }

        return result;
    }

    public static OrderDTO.OrderContext getOrderContext(Id orderId) {
        if (orderId == null) {
            throw new OrderServiceException('Order Id is required.');
        }

        Order ord = OrderSelector.getOrderWithItemsById(orderId);
        if (ord == null) {
            throw new OrderServiceException('Order not found or you do not have access to view it.');
        }

        return buildOrderContext(ord, ord.OrderItems);
    }

    public static OrderDTO.OrderContext addProductToOrder(Id orderId, Id pricebookEntryId) {
        if (orderId == null || pricebookEntryId == null) {
            throw new OrderServiceException('Order Id and Pricebook Entry Id are required.');
        }

        Order ord = loadUnlockedOrderForUpdate(orderId);

        Id standardPbId = OrderSelector.getStandardPricebookId();
        if (ord.Pricebook2Id != null && ord.Pricebook2Id != standardPbId) {
            throw new OrderServiceException(
                'This order is linked to a non-standard Pricebook. Products from the Standard Pricebook cannot be added.'
            );
        }

        PricebookEntry pbe = OrderSelector.getActiveStandardPricebookEntry(pricebookEntryId, standardPbId);
        if (pbe == null) {
            throw new OrderServiceException('The selected product is no longer active in the Standard Pricebook.');
        }

        if (OrderSelector.isMultiCurrencyOrg()) {
            String orderCurrency = extractCurrencyCode(ord);
            String pbeCurrency = String.valueOf(pbe.get('CurrencyIsoCode'));
            if (orderCurrency != pbeCurrency) {
                throw new OrderServiceException('Product currency does not match the Order currency.');
            }
        }

        if (ord.Pricebook2Id == null) {
            Database.update(
                new Order(Id = ord.Id, Pricebook2Id = standardPbId),
                AccessLevel.USER_MODE
            );
            ord.Pricebook2Id = standardPbId;
        }

        OrderItem existingItem = OrderSelector.getOrderItemForProduct(orderId, pricebookEntryId);
        if (existingItem != null) {
            Database.update(
                new OrderItem(Id = existingItem.Id, Quantity = existingItem.Quantity + 1),
                AccessLevel.USER_MODE
            );
        } else {
            OrderItem newItem = new OrderItem(
                OrderId = orderId,
                PricebookEntryId = pbe.Id,
                Quantity = 1,
                UnitPrice = pbe.UnitPrice
            );
            Database.insert(newItem, AccessLevel.USER_MODE);
        }

        return buildOrderContext(ord, OrderSelector.getOrderItemsByOrderId(orderId));
    }

    public static OrderDTO.OrderContext decrementOrderItem(Id orderId, Id orderItemId) {
        if (orderId == null || orderItemId == null) {
            throw new OrderServiceException('Order Id and Order Item Id are required.');
        }

        Order ord = loadUnlockedOrderForUpdate(orderId);

        OrderItem item = OrderSelector.getOrderItemById(orderId, orderItemId);
        if (item == null) {
            throw new OrderServiceException('Order product not found on this order.');
        }

        if (item.Quantity <= 1) {
            Database.delete(item, AccessLevel.USER_MODE);
        } else {
            Database.update(
                new OrderItem(Id = item.Id, Quantity = item.Quantity - 1),
                AccessLevel.USER_MODE
            );
        }

        return buildOrderContext(ord, OrderSelector.getOrderItemsByOrderId(orderId));
    }

    public static OrderDTO.OrderContext removeOrderItem(Id orderId, Id orderItemId) {
        if (orderId == null || orderItemId == null) {
            throw new OrderServiceException('Order Id and Order Item Id are required.');
        }

        Order ord = loadUnlockedOrderForUpdate(orderId);

        OrderItem item = OrderSelector.getOrderItemById(orderId, orderItemId);
        if (item == null) {
            throw new OrderServiceException('Order product not found on this order.');
        }

        Database.delete(item, AccessLevel.USER_MODE);
        return buildOrderContext(ord, OrderSelector.getOrderItemsByOrderId(orderId));
    }

    public static OrderDTO.OrderContext buildOrderContext(Order ord, List<OrderItem> orderItems) {
        OrderDTO.OrderContext ctx = new OrderDTO.OrderContext();
        ctx.orderId = ord.Id;
        ctx.orderNumber = ord.OrderNumber;
        ctx.accountName = ord.Account != null ? ord.Account.Name : '';
        ctx.orderType = (Schema.sObjectType.Order.fields.Type.isAccessible() && ord.get('Type') != null)
            ? String.valueOf(ord.get('Type'))
            : '';
        ctx.orderStatus = ord.Status;
        ctx.pricebook2Id = ord.Pricebook2Id;
        ctx.currencyIsoCode = extractCurrencyCode(ord);
        ctx.isLocked = (ord.StatusCode == STATUS_CODE_ACTIVATED);
        ctx.usesNonStandardPricebook = (
            ord.Pricebook2Id != null && ord.Pricebook2Id != OrderSelector.getStandardPricebookId()
        );

        if (orderItems != null) {
            for (OrderItem item : orderItems) {
                OrderDTO.OrderLineItem line = new OrderDTO.OrderLineItem();
                line.orderItemId = item.Id;
                line.pricebookEntryId = item.PricebookEntryId;
                line.product2Id = item.PricebookEntry.Product2Id;
                line.productName = item.PricebookEntry.Product2.Name;
                line.productFamily = item.PricebookEntry.Product2.Family;
                line.unitPrice = item.UnitPrice;
                line.listPrice = item.PricebookEntry.UnitPrice;
                line.quantity = item.Quantity;
                line.totalPrice = (item.UnitPrice != null && item.Quantity != null)
                    ? (item.UnitPrice * item.Quantity).setScale(2, RoundingMode.HALF_UP)
                    : 0;
                ctx.items.add(line);
            }
        }

        return ctx;
    }

    private static Order loadUnlockedOrderForUpdate(Id orderId) {
        Order ord = OrderSelector.getOrderForUpdate(orderId);
        if (ord == null) {
            throw new OrderServiceException('Order not found or you do not have access to modify it.');
        }
        if (ord.StatusCode == STATUS_CODE_ACTIVATED) {
            throw new OrderServiceException('This order has been sent and activated. No further changes are allowed.');
        }
        return ord;
    }

    private static String extractCurrencyCode(Order ord) {
        if (OrderSelector.isMultiCurrencyOrg() && ord.get('CurrencyIsoCode') != null) {
            return String.valueOf(ord.get('CurrencyIsoCode'));
        }
        return UserInfo.getDefaultCurrency();
    }
}