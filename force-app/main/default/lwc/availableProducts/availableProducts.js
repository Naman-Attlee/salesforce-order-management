import { LightningElement, api, wire } from 'lwc';
import { CurrentPageReference } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import {
    MessageContext,
    publish,
    subscribe,
    unsubscribe,
    APPLICATION_SCOPE
} from 'lightning/messageService';
import ORDER_MANAGEMENT_CHANNEL from '@salesforce/messageChannel/OrderManagementChannel__c';
import getAvailableProducts from '@salesforce/apex/OrderPageController.getAvailableProducts';

const PAGE_SIZE = 25;

const COLUMNS = [
    {
        label: 'Name',
        fieldName: 'name',
        type: 'text',
        wrapText: true
    },
    {
        label: 'List Price',
        fieldName: 'listPrice',
        type: 'currency',
        cellAttributes: { alignment: 'left' },
        typeAttributes: {
            currencyCode: { fieldName: 'currencyIsoCode' },
            currencyDisplayAs: 'symbol'
        }
    },
    {
        type: 'button',
        initialWidth: 105,
        typeAttributes: {
            label: 'Add',
            name: 'add_product',
            title: 'Add product to order',
            variant: 'brand-outline',
            iconName: 'utility:add',
            disabled: { fieldName: 'disableAdd' }
        }
    }
];

export default class AvailableProducts extends LightningElement {
    columns = COLUMNS;
    products = [];
    hasMore = false;
    lastPbeId = null;
    isInitialLoading = false;
    isLoadingMore = false;
    isOrderLocked = false;
    usesNonStandardPricebook = false;
    errorMessage = '';
    
    _recordId;
    urlOrderId;
    loadedIds = new Set();
    loadRequestId = 0;
    hasLoadedCatalog = false;
    loadedOrderId;
    subscription = null;
    messageContext;

    @api
    get recordId() {
        return this._recordId;
    }
    set recordId(value) {
        this._recordId = value;
        this.initializeForOrder();
    }

    @wire(CurrentPageReference)
    wiredPageRef(pageRef) {
        const paramId = pageRef?.state?.c__orderId || null;
        if (paramId !== this.urlOrderId) {
            this.urlOrderId = paramId;
            this.initializeForOrder();
        }
    }

    @wire(MessageContext)
    wiredMessageContext(context) {
        this.messageContext = context;
        if (context && !this.subscription) {
            this.subscribeToChannel();
            this.requestOrderState();
        }
    }

    connectedCallback() {
        if (!this.hasLoadedCatalog) {
            this.loadProducts(true);
        }
    }

    disconnectedCallback() {
        if (this.subscription) {
            unsubscribe(this.subscription);
            this.subscription = null;
        }
    }

    get effectiveOrderId() {
        return this._recordId || this.urlOrderId || null;
    }

    get isAddDisabled() {
        return !this.effectiveOrderId || this.isOrderLocked || this.usesNonStandardPricebook;
    }

    get hasProducts() {
        return this.products.length > 0;
    }

    get loadedCount() {
        return this.products.length;
    }

    get showEmptyState() {
        return !this.isInitialLoading && !this.hasProducts && !this.errorMessage;
    }

    get showNoOrderNotice() {
        return !this.effectiveOrderId;
    }

    initializeForOrder() {
        const currentId = this.effectiveOrderId;
        if (currentId && currentId !== this.loadedOrderId) {
            this.loadedOrderId = currentId;
            this.isOrderLocked = false;
            this.usesNonStandardPricebook = false;
            this.loadProducts(true);
            this.requestOrderState();
        } else {
            this.syncRowDisabledState();
        }
    }

    subscribeToChannel() {
        this.subscription = subscribe(
            this.messageContext,
            ORDER_MANAGEMENT_CHANNEL,
            (message) => this.handleChannelMessage(message),
            { scope: APPLICATION_SCOPE }
        );
    }

    requestOrderState() {
        if (!this.messageContext || !this.effectiveOrderId) {
            return;
        }
        publish(this.messageContext, ORDER_MANAGEMENT_CHANNEL, {
            action: 'REQUEST_ORDER_STATE',
            orderId: this.effectiveOrderId
        });
    }

    handleChannelMessage(message) {
        if (!message || message.orderId !== this.effectiveOrderId) {
            return;
        }
        if (message.action === 'ORDER_LOCKED' || message.action === 'ORDER_STATE') {
            this.isOrderLocked = Boolean(message.isLocked);
            if (message.action === 'ORDER_STATE' && typeof message.usesNonStandardPricebook === 'boolean') {
                this.usesNonStandardPricebook = message.usesNonStandardPricebook;
            }
            this.syncRowDisabledState();
        }
    }

    async loadProducts(reset = false) {
        if (reset) {
            this.isInitialLoading = true;
            this.isLoadingMore = false;
            this.lastPbeId = null;
            this.loadedIds = new Set();
            this.errorMessage = '';
        } else {
            if (this.isInitialLoading || this.isLoadingMore || !this.hasMore) {
                return;
            }
            this.isLoadingMore = true;
        }

        const requestId = ++this.loadRequestId;
        this.hasLoadedCatalog = true;

        try {
            const result = await getAvailableProducts({
                orderId: this.effectiveOrderId,
                lastPbeId: this.lastPbeId,
                pageSize: PAGE_SIZE
            });

            if (requestId !== this.loadRequestId) {
                return;
            }

            const incoming = (result.products || [])
                .filter((item) => !this.loadedIds.has(item.pricebookEntryId))
                .map((item) => {
                    this.loadedIds.add(item.pricebookEntryId);
                    return {
                        ...item,
                        currencyIsoCode: item.currencyIsoCode || result.currencyIsoCode,
                        disableAdd: this.isAddDisabled
                    };
                });

            this.products = reset ? incoming : [...this.products, ...incoming];
            this.hasMore = Boolean(result.hasMore);
            this.lastPbeId = result.lastPricebookEntryId || this.lastPbeId;
        } catch (error) {
            if (requestId !== this.loadRequestId) {
                return;
            }
            this.errorMessage = this.extractErrorMessage(error);
            this.hasMore = false;
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Error Loading Products',
                    message: this.errorMessage,
                    variant: 'error'
                })
            );
        } finally {
            if (requestId === this.loadRequestId) {
                this.isInitialLoading = false;
                this.isLoadingMore = false;
            }
        }
    }

    handleLoadMore() {
        this.loadProducts(false);
    }

    handleRefresh() {
        this.loadProducts(true);
    }

    handleRowAction(event) {
        const actionName = event.detail.action?.name;
        const row = event.detail.row;

        if (actionName !== 'add_product' || !row?.pricebookEntryId || this.isAddDisabled) {
            return;
        }

        if (!this.messageContext) {
            return;
        }

        publish(this.messageContext, ORDER_MANAGEMENT_CHANNEL, {
            action: 'ADD_PRODUCT',
            orderId: this.effectiveOrderId,
            pricebookEntryId: row.pricebookEntryId
        });
    }

    syncRowDisabledState() {
        if (!this.products.length) {
            return;
        }
        const disabled = this.isAddDisabled;
        this.products = this.products.map((row) => ({
            ...row,
            disableAdd: disabled
        }));
    }

    extractErrorMessage(error) {
        if (error?.body?.message) {
            return error.body.message;
        }
        if (Array.isArray(error?.body) && error.body.length > 0) {
            return error.body.map((e) => e.message).join(', ');
        }
        return error?.message || 'An unexpected error occurred while loading products.';
    }
}