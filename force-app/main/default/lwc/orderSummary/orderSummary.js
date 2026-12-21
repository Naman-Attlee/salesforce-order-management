import { LightningElement, api, wire } from 'lwc';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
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
import getOrderContext from '@salesforce/apex/OrderPageController.getOrderContext';
import addProductToOrder from '@salesforce/apex/OrderPageController.addProductToOrder';
import decrementOrderItem from '@salesforce/apex/OrderPageController.decrementOrderItem';
import removeOrderItem from '@salesforce/apex/OrderPageController.removeOrderItem';
import sendOrder from '@salesforce/apex/OrderPageController.sendOrder';
import { calculateLineTotal, calculateOrderTotals } from './orderCalculations';

const BASE_COLUMNS = [
    {
        label: 'Name',
        fieldName: 'productName',
        type: 'text',
        wrapText: true
    },
    {
        label: 'Unit Price',
        fieldName: 'unitPrice',
        type: 'currency',
        cellAttributes: { alignment: 'left' },
        typeAttributes: {
            currencyCode: { fieldName: 'currencyIsoCode' },
            currencyDisplayAs: 'symbol'
        }
    },
    {
        label: 'Quantity',
        fieldName: 'quantity',
        type: 'number',
        initialWidth: 95,
        cellAttributes: { alignment: 'left' }
    },
    {
        label: 'Total Price',
        fieldName: 'totalPrice',
        type: 'currency',
        cellAttributes: { alignment: 'left' },
        typeAttributes: {
            currencyCode: { fieldName: 'currencyIsoCode' },
            currencyDisplayAs: 'symbol'
        }
    }
];

const ACTION_COLUMN = {
    type: 'action',
    typeAttributes: {
        rowActions: [
            { label: 'Decrease Qty (-1)', name: 'decrement_item' },
            { label: 'Remove Item', name: 'remove_item' }
        ]
    }
};

const EDITABLE_COLUMNS = [...BASE_COLUMNS, ACTION_COLUMN];

export default class OrderSummary extends LightningElement {
    orderNumber = '';
    accountName = '';
    orderStatus = '';
    currencyIsoCode = 'USD';
    isLocked = false;
    usesNonStandardPricebook = false;
    orderItems = [];
    familySubtotals = [];
    totalOrderPrice = 0;

    isLoading = false;
    pendingOperations = 0;
    errorMessage = '';

    _recordId;
    urlOrderId;
    loadedOrderId;
    subscription = null;
    messageContext;
    operationQueue = Promise.resolve();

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
            this.broadcastOrderState();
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

    get showMissingOrderId() {
        return !this.effectiveOrderId;
    }

    get isBusy() {
        return this.isLoading || this.pendingOperations > 0;
    }

    get cardTitle() {
        return this.orderNumber ? `Order ${this.orderNumber}` : 'Current Order';
    }

    get statusIcon() {
        return this.isLocked ? 'utility:lock' : 'utility:edit';
    }

    get columns() {
        return this.isLocked ? BASE_COLUMNS : EDITABLE_COLUMNS;
    }

    get hasItems() {
        return this.orderItems.length > 0;
    }

    get showEmptyOrder() {
        return !this.isLoading && !this.hasItems && !this.errorMessage;
    }

    get hasFamilySubtotals() {
        return this.familySubtotals.length > 0;
    }

    get showSendButton() {
        return Boolean(this.effectiveOrderId);
    }

    get isSendDisabled() {
        return this.isLocked || this.isBusy || !this.hasItems || this.usesNonStandardPricebook;
    }

    initializeForOrder() {
        const currentId = this.effectiveOrderId;
        if (currentId && currentId !== this.loadedOrderId) {
            this.loadedOrderId = currentId;
            this.loadOrder();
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

    handleChannelMessage(message) {
        if (!message || message.orderId !== this.effectiveOrderId) {
            return;
        }
        if (message.action === 'ADD_PRODUCT' && message.pricebookEntryId) {
            this.enqueueOperation(() => this.executeAddProduct(message.pricebookEntryId));
        } else if (message.action === 'REQUEST_ORDER_STATE') {
            this.broadcastOrderState();
        }
    }

    broadcastOrderState() {
        if (!this.messageContext || !this.effectiveOrderId) {
            return;
        }
        publish(this.messageContext, ORDER_MANAGEMENT_CHANNEL, {
            action: 'ORDER_STATE',
            orderId: this.effectiveOrderId,
            isLocked: this.isLocked,
            usesNonStandardPricebook: this.usesNonStandardPricebook
        });
    }

    async loadOrder() {
        this.isLoading = true;
        this.errorMessage = '';
        try {
            const ctx = await getOrderContext({ orderId: this.effectiveOrderId });
            this.applyOrderContext(ctx);
        } catch (error) {
            this.errorMessage = this.extractErrorMessage(error);
            this.resetOrderState();
        } finally {
            this.isLoading = false;
        }
    }

    enqueueOperation(operationFn) {
        this.pendingOperations += 1;
        this.operationQueue = this.operationQueue
            .then(() => operationFn())
            .catch(() => {})
            .finally(() => {
                this.pendingOperations = Math.max(0, this.pendingOperations - 1);
            });
    }

    async executeAddProduct(pricebookEntryId) {
        const targetOrderId = this.effectiveOrderId;
        if (!targetOrderId || this.isLocked) {
            return;
        }
        try {
            const ctx = await addProductToOrder({
                orderId: targetOrderId,
                pricebookEntryId
            });
            if (targetOrderId === this.effectiveOrderId) {
                this.applyOrderContext(ctx);
            }
        } catch (error) {
            this.showToast('Unable to Add Product', this.extractErrorMessage(error), 'error');
        }
    }

    handleRowAction(event) {
        const actionName = event.detail.action?.name;
        const row = event.detail.row;
        if (!row?.orderItemId || this.isLocked) {
            return;
        }

        if (actionName === 'decrement_item') {
            this.enqueueOperation(() => this.executeDecrement(row.orderItemId));
        } else if (actionName === 'remove_item') {
            this.enqueueOperation(() => this.executeRemove(row.orderItemId));
        }
    }

    async executeDecrement(orderItemId) {
        const targetOrderId = this.effectiveOrderId;
        if (!targetOrderId || this.isLocked) {
            return;
        }
        try {
            const ctx = await decrementOrderItem({
                orderId: targetOrderId,
                orderItemId
            });
            if (targetOrderId === this.effectiveOrderId) {
                this.applyOrderContext(ctx);
            }
        } catch (error) {
            this.showToast('Unable to Update Quantity', this.extractErrorMessage(error), 'error');
        }
    }

    async executeRemove(orderItemId) {
        const targetOrderId = this.effectiveOrderId;
        if (!targetOrderId || this.isLocked) {
            return;
        }
        try {
            const ctx = await removeOrderItem({
                orderId: targetOrderId,
                orderItemId
            });
            if (targetOrderId === this.effectiveOrderId) {
                this.applyOrderContext(ctx);
                this.showToast('Product Removed', 'The item was removed from the order.', 'success');
            }
        } catch (error) {
            this.showToast('Unable to Remove Product', this.extractErrorMessage(error), 'error');
        }
    }

    handleSendOrder() {
        if (this.isSendDisabled) {
            return;
        }
        this.enqueueOperation(() => this.executeSendOrder());
    }

    async executeSendOrder() {
        const targetOrderId = this.effectiveOrderId;
        if (!targetOrderId || this.isLocked) {
            return;
        }
        try {
            const ctx = await sendOrder({ orderId: targetOrderId });
            if (targetOrderId === this.effectiveOrderId) {
                this.applyOrderContext(ctx);
            }
            this.showToast(
                'Order Sent',
                'The order has been sent to the external API and locked from further changes.',
                'success'
            );
            try {
                await notifyRecordUpdateAvailable([{ recordId: targetOrderId }]);
            } catch {
                // Non-fatal: Order is already sent and locked; ignore LDS cache refresh errors (e.g., AppPage).
            }
        } catch (error) {
            this.showToast('Unable to Send Order', this.extractErrorMessage(error), 'error');
        }
    }

    applyOrderContext(ctx) {
        this.orderNumber = ctx.orderNumber || '';
        this.accountName = ctx.accountName || '';
        this.orderStatus = ctx.orderStatus || '';
        this.currencyIsoCode = ctx.currencyIsoCode || 'USD';
        this.isLocked = Boolean(ctx.isLocked);
        this.usesNonStandardPricebook = Boolean(ctx.usesNonStandardPricebook);
        this.errorMessage = '';

        this.orderItems = (ctx.items || []).map((item) => ({
            ...item,
            currencyIsoCode: this.currencyIsoCode,
            totalPrice: calculateLineTotal(item.unitPrice, item.quantity)
        }));

        const { familySubtotals, totalOrderPrice } = calculateOrderTotals(this.orderItems);
        this.familySubtotals = familySubtotals;
        this.totalOrderPrice = totalOrderPrice;

        this.broadcastOrderState();
    }

    resetOrderState() {
        this.orderNumber = '';
        this.accountName = '';
        this.orderStatus = '';
        this.isLocked = false;
        this.usesNonStandardPricebook = false;
        this.orderItems = [];
        this.familySubtotals = [];
        this.totalOrderPrice = 0;
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    extractErrorMessage(error) {
        if (error?.body?.message) {
            return error.body.message;
        }
        if (Array.isArray(error?.body) && error.body.length > 0) {
            return error.body.map((e) => e.message).join(', ');
        }
        return error?.message || 'An unexpected error occurred.';
    }
}