public with sharing class OrderCalloutService {
    @TestVisible
    private static final String NAMED_CREDENTIAL_ENDPOINT = 'callout:Order_External_API/orders';
    private static final Integer TIMEOUT_MS = 15000;

    public class OrderPayload {
        public String accountName;
        public String orderNumber;
        public String orderType;
        public String orderStatus;
        public List<OrderProductPayload> orderProducts;

        public OrderPayload() {
            this.orderProducts = new List<OrderProductPayload>();
        }
    }

    public class OrderProductPayload {
        public String productName;
        public Decimal listPrice;
        public Decimal quantity;
    }

    public static OrderDTO.OrderContext sendOrder(Id orderId) {
        if (orderId == null) {
            throw new OrderService.OrderServiceException('Order Id is required to send the order.');
        }

        Order ord = OrderSelector.getOrderWithItemsById(orderId);
        if (ord == null) {
            throw new OrderService.OrderServiceException('Order not found or you do not have access to it.');
        }
        if (ord.StatusCode == OrderService.STATUS_CODE_ACTIVATED) {
            throw new OrderService.OrderServiceException('This order has already been sent and locked.');
        }
        if (ord.OrderItems == null || ord.OrderItems.isEmpty()) {
            throw new OrderService.OrderServiceException('Add at least one product before sending the order.');
        }
        if (!Schema.sObjectType.Order.isUpdateable() || !Schema.sObjectType.Order.fields.Status.isUpdateable()) {
            throw new OrderService.OrderServiceException('You do not have permission to activate this order.');
        }

        // 1. Build JSON payload
        OrderPayload payload = buildPayload(ord);

        // 2. Execute HTTP POST before any DML to avoid uncommitted work CalloutException
        HttpRequest req = new HttpRequest();
        req.setEndpoint(NAMED_CREDENTIAL_ENDPOINT);
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        req.setHeader('Idempotency-Key', String.valueOf(ord.Id));
        req.setHeader('Accept', 'application/json');
        req.setTimeout(TIMEOUT_MS);
        req.setBody(JSON.serialize(payload));

        HttpResponse res;
        try {
            res = new Http().send(req);
        } catch (CalloutException ex) {
            throw new OrderService.OrderServiceException(
                'Failed to reach external order API: ' + ex.getMessage()
            );
        }

        Integer statusCode = res.getStatusCode();
        if (statusCode < 200 || statusCode >= 300) {
            throw new OrderService.OrderServiceException(
                'External API rejected the order (HTTP ' + statusCode + '). Order remains editable.'
            );
        }

        // 3. Lock the Order in Salesforce only after a 2xx response (partial SObject update for USER_MODE)
        Order orderToLock = OrderSelector.getOrderForUpdate(orderId);
        if (orderToLock == null) {
            throw new OrderService.OrderServiceException('Order could not be locked after sending.');
        }
        if (orderToLock.StatusCode != OrderService.STATUS_CODE_ACTIVATED) {
            Database.update(
                new Order(Id = orderToLock.Id, Status = OrderService.STATUS_ACTIVATED),
                AccessLevel.USER_MODE
            );
        }

        // Re-query so Salesforce-computed StatusCode = 'Activated' is returned
        return OrderService.getOrderContext(orderId);
    }

    @TestVisible
    private static OrderPayload buildPayload(Order ord) {
        OrderPayload payload = new OrderPayload();
        payload.accountName = ord.Account != null && ord.Account.Name != null ? ord.Account.Name : '';
        payload.orderNumber = ord.OrderNumber != null ? ord.OrderNumber : '';
        payload.orderType = (Schema.sObjectType.Order.fields.Type.isAccessible() && ord.get('Type') != null)
            ? String.valueOf(ord.get('Type'))
            : '';
        payload.orderStatus = ord.Status != null ? ord.Status : '';

        for (OrderItem item : ord.OrderItems) {
            OrderProductPayload prod = new OrderProductPayload();
            prod.productName = item.PricebookEntry?.Product2?.Name;
            prod.listPrice = item.PricebookEntry?.UnitPrice;
            prod.quantity = item.Quantity;
            payload.orderProducts.add(prod);
        }

        return payload;
    }
}