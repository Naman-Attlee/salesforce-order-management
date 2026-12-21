public with sharing class OrderPageController {

    @AuraEnabled
    public static OrderDTO.ProductPageResult getAvailableProducts(
        Id orderId,
        Id lastPbeId,
        Integer pageSize
    ) {
        try {
            return OrderService.getAvailableProducts(orderId, lastPbeId, pageSize);
        } catch (Exception ex) {
            throw buildAuraException(ex);
        }
    }

    @AuraEnabled
    public static OrderDTO.OrderContext getOrderContext(Id orderId) {
        try {
            return OrderService.getOrderContext(orderId);
        } catch (Exception ex) {
            throw buildAuraException(ex);
        }
    }

    @AuraEnabled
    public static OrderDTO.OrderContext addProductToOrder(Id orderId, Id pricebookEntryId) {
        try {
            return OrderService.addProductToOrder(orderId, pricebookEntryId);
        } catch (Exception ex) {
            throw buildAuraException(ex);
        }
    }

    @AuraEnabled
    public static OrderDTO.OrderContext decrementOrderItem(Id orderId, Id orderItemId) {
        try {
            return OrderService.decrementOrderItem(orderId, orderItemId);
        } catch (Exception ex) {
            throw buildAuraException(ex);
        }
    }

    @AuraEnabled
    public static OrderDTO.OrderContext removeOrderItem(Id orderId, Id orderItemId) {
        try {
            return OrderService.removeOrderItem(orderId, orderItemId);
        } catch (Exception ex) {
            throw buildAuraException(ex);
        }
    }

    @AuraEnabled
    public static OrderDTO.OrderContext sendOrder(Id orderId) {
        try {
            return OrderCalloutService.sendOrder(orderId);
        } catch (Exception ex) {
            throw buildAuraException(ex);
        }
    }

    @TestVisible
    private static AuraHandledException buildAuraException(Exception ex) {
        String message = 'An unexpected error occurred while processing your order. Please try again or contact your administrator.';

        if (ex instanceof OrderService.OrderServiceException) {
            message = ex.getMessage();
        } else if (ex instanceof DmlException) {
            DmlException dmlEx = (DmlException) ex;
            message = dmlEx.getNumDml() > 0 ? dmlEx.getDmlMessage(0) : message;
        } else if (ex instanceof QueryException || ex instanceof System.NoAccessException) {
            message = 'You do not have sufficient permissions to access or modify this order.';
        }

        AuraHandledException ahe = new AuraHandledException(message);
        ahe.setMessage(message);
        return ahe;
    }
}