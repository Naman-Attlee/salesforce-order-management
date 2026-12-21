public with sharing class OrderDTO {
    public class ProductEntry {
        @AuraEnabled public Id pricebookEntryId;
        @AuraEnabled public Id product2Id;
        @AuraEnabled public String name;
        @AuraEnabled public String productFamily;
        @AuraEnabled public Decimal listPrice;
        @AuraEnabled public String currencyIsoCode;
    }

    public class ProductPageResult {
        @AuraEnabled public List<ProductEntry> products;
        @AuraEnabled public Boolean hasMore;
        @AuraEnabled public Id lastPricebookEntryId;
        @AuraEnabled public String currencyIsoCode;

        public ProductPageResult() {
            this.products = new List<ProductEntry>();
            this.hasMore = false;
        }
    }

    public class OrderLineItem {
        @AuraEnabled public Id orderItemId;
        @AuraEnabled public Id pricebookEntryId;
        @AuraEnabled public Id product2Id;
        @AuraEnabled public String productName;
        @AuraEnabled public String productFamily;
        @AuraEnabled public Decimal unitPrice;
        @AuraEnabled public Decimal listPrice;
        @AuraEnabled public Decimal quantity;
        @AuraEnabled public Decimal totalPrice;
    }

    public class OrderContext {
        @AuraEnabled public Id orderId;
        @AuraEnabled public String orderNumber;
        @AuraEnabled public String accountName;
        @AuraEnabled public String orderType;
        @AuraEnabled public String orderStatus;
        @AuraEnabled public Id pricebook2Id;
        @AuraEnabled public String currencyIsoCode;
        @AuraEnabled public Boolean isLocked;
        @AuraEnabled public Boolean usesNonStandardPricebook;
        @AuraEnabled public List<OrderLineItem> items;

        public OrderContext() {
            this.items = new List<OrderLineItem>();
            this.isLocked = false;
            this.usesNonStandardPricebook = false;
        }
    }
}