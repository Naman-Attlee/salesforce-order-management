# Salesforce Order Management (LWC & External Integration)

A Salesforce DX implementation providing a two-component Lightning Web Component (LWC) Order Management workspace backed by a layered Apex architecture and a RESTful external API integration. Users can browse active Standard Pricebook products with infinite scrolling, build and edit Draft Orders with real-time client-side subtotal calculations, and dispatch finalized orders to an external endpoint with post-transmission locking.

---

## Features

- **Paginated Product Catalog (`availableProducts`)**
  - Displays active Standard Pricebook products (`Name`, `List Price`, and `Add` action) using keyset pagination (`25` records per page) and infinite scrolling—scaling past SOQL's 2,000-row `OFFSET` limit.
  - Protects against stale async responses during rapid refreshes or order switches using a monotonic request sequence guard (`loadRequestId`).
- **Interactive Order Summary (`orderSummary`)**
  - Displays current Order line items (`Name`, `Unit Price`, `Quantity`, `Total Price`) with row actions to decrement quantity (`-1`, auto-deleting at `0`) or remove an item completely.
  - Serializes rapid add/decrement/remove/send actions through a client-side `Promise` queue (`operationQueue`) to prevent race conditions.
  - Calculates line totals, alphabetically sorted **Product Family subtotals** (with missing/blank families grouped as `Uncategorized` and pinned last), and **Total Order Price** client-side using integer-cent arithmetic (`orderCalculations.js`) to eliminate IEEE 754 floating-point drift.
- **Decoupled Cross-Component Communication**
  - Coordinates `availableProducts` and `orderSummary` via Lightning Message Service (`OrderManagementChannel__c`) with a bidirectional state handshake (`REQUEST_ORDER_STATE` ↔ `ORDER_STATE`) so lock status and Pricebook warnings stay synchronized regardless of component mount order.
  - Supports both **Order Lightning Record Pages** (via `@api recordId`) and standalone **Lightning App Pages** (via `?c__orderId=<OrderId>`).
- **External API Integration & Order Locking (`OrderCalloutService`)**
  - Sends a structured JSON `POST` request via modern **Named Credentials** and **External Credentials** (`callout:Order_External_API/orders`) with an `Idempotency-Key` header.
  - Performs pre-flight validation (access, status, non-empty cart, and `Order.Status` updateability) *before* issuing the HTTP callout, and activates/locks the Order in Salesforce *only* after receiving a `2xx` response.
  - Refreshes Lightning Data Service (`notifyRecordUpdateAvailable`) so standard Salesforce UI components (such as the Order Path) immediately reflect `Activated` status without a page reload.

---

## Architecture

### Layered Apex Design

| Layer | Class | Responsibility |
| :--- | :--- | :--- |
| **Controller** | `OrderPageController` | Thin `@AuraEnabled` entry point; delegates to service classes and maps exceptions into sanitized `AuraHandledException` responses. |
| **Service** | `OrderService` | Business rules, Standard Pricebook enforcement, currency validation, `FOR UPDATE` row locking, and DTO mapping. |
| **Integration** | `OrderCalloutService` | Pre-flight checks, JSON payload construction, HTTP `POST` callout execution, and post-`2xx` Order activation. |
| **Selector** | `OrderSelector` | Centralized SOQL queries with `AccessLevel.USER_MODE`, cached Standard Pricebook ID lookup, and keyset pagination. |
| **DTO** | `OrderDTO` | Strongly typed `@AuraEnabled` wrapper classes (`ProductPageResult`, `ProductEntry`, `OrderContext`, `OrderLineItem`). |

### Project Structure

```text
force-app/main/default/
├── classes/
│   ├── OrderPageController.cls
│   ├── OrderPageControllerTest.cls
│   ├── OrderService.cls
│   ├── OrderSelector.cls
│   ├── OrderCalloutService.cls
│   ├── OrderCalloutServiceTest.cls
│   └── OrderDTO.cls
├── lwc/
│   ├── availableProducts/
│   │   ├── availableProducts.html
│   │   ├── availableProducts.js
│   │   ├── availableProducts.css
│   │   └── availableProducts.js-meta.xml
│   └── orderSummary/
│       ├── orderSummary.html
│       ├── orderSummary.js
│       ├── orderSummary.css
│       ├── orderCalculations.js
│       └── orderSummary.js-meta.xml
├── messageChannels/
│   └── OrderManagementChannel.messageChannel-meta.xml
├── namedCredentials/
│   └── Order_External_API.namedCredential-meta.xml
├── externalCredentials/
│   └── Order_External_API_Auth.externalCredential-meta.xml
├── permissionsets/
│   └── Order_External_API_Access.permissionset-meta.xml
├── flexipages/
│ ├── Order_Record_Page.flexipage-meta.xml
│ └── Order_Manager_Page.flexipage-meta.xml
└── tabs/
 └── Order_Manager.tab-meta.xml
scripts/
└── apex/
    └── seedData.apex
```

---

## Key Design Decisions & Edge Cases Handled

- **Security & FLS Enforcement:** All Apex classes use `with sharing`, and all queries and DML operations run in `AccessLevel.USER_MODE` / `WITH USER_MODE`. DML updates use partial SObject instances (only modified fields populated) to avoid spurious FLS failures on read-only fields, and `Order.Type` is guarded with `Schema.sObjectType.Order.fields.Type.isAccessible()` so orgs where `Order.Type` is hidden by default do not fail header queries.
- **No Uncommitted Work Before Callout:** `OrderCalloutService.sendOrder` performs read-only validation and fires the HTTP `POST` before executing any DML. Only upon receiving an HTTP `2xx` status does it acquire a `FOR UPDATE` lock and set `Status = 'Activated'`. Any `CalloutException` or non-`2xx` response leaves the Order in `Draft` and editable.
- **Standard Pricebook & Multi-Currency Safety:**
  - Draft Orders without a Pricebook are automatically linked to the Standard Pricebook when the first product is added.
  - Orders linked to a non-standard Pricebook display a warning banner and disable additions/sending rather than throwing silent DML errors.
  - Multi-currency queries and currency matching are dynamically toggled via `UserInfo.isMultiCurrencyOrganization()`, allowing clean deployment in both single-currency and multi-currency orgs.
- **Client-Side Cent Precision:** `orderCalculations.js` converts currency inputs to integer cents (with a `Number.EPSILON` rounding guard) before multiplying and aggregating, preventing drift such as `0.10 + 0.20 = 0.30000000000000004`.
- **Stable Rendering:** `orderSummary.js` pre-allocates `BASE_COLUMNS` and `EDITABLE_COLUMNS` at module scope so `lightning-datatable` does not re-initialize columns on every state update.

---

## Design Choices
 
- **Layered Apex (controller -> service -> selector):** keeps SOQL and business rules in testable classes; the controller only maps errors for the UI.
- **Lightning Message Service between the components:** they stay decoupled, so the same pair works on a record page or an App Page.
- **Totals calculated in the LWC with integer cents:** the brief asks for client-side subtotals, and cents avoid floating-point drift.
- **Callout before DML:** the external API is called before any DML, and the Order is activated only after a 2xx response. The Order Id is sent as the `Idempotency-Key`.
 
---
 
## External API Contract

**Endpoint:** `POST callout:Order_External_API/orders`  
**Timeout:** `15000 ms`  
**Headers:**
- `Content-Type: application/json`
- `Accept: application/json`
- `Idempotency-Key: <Order.Id>`

**Sample Request Payload:**

```json
{
  "accountName": "Order Manager Demo Account",
  "orderNumber": "00000104",
  "orderType": "",
  "orderStatus": "Draft",
  "orderProducts": [
    {
      "productName": "Enterprise Laptop",
      "listPrice": 1299.99,
      "quantity": 2
    },
    {
      "productName": "USB-C Dock",
      "listPrice": 149.50,
      "quantity": 1
    }
  ]
}
```

> **Note on `orderStatus`:** The payload reflects the Order's live status (`Draft`) at the moment of transmission; the status transitions to `Activated` in Salesforce strictly after the external system acknowledges receipt with a `2xx` response.

---

## Setup & Deployment

### Prerequisites
- [Salesforce CLI (`sf`)](https://developer.salesforce.com/tools/salesforcecli)
- A Salesforce Developer Edition org or Scratch Org authenticated via `sf org login web`

### 1. Deploy Source Metadata

```bash
sf project deploy start --source-dir force-app
```

### 2. Assign the Integration Permission Set

Assign `Order_External_API_Access` to your user so `AccessLevel.USER_MODE` callouts can access the External Credential principal. The same permission set also makes the **Order Manager** tab visible:

```bash
sf org assign permset --name Order_External_API_Access
```

### 3. Configure the External Endpoint

1. Navigate to **Setup → Named Credentials → `Order_External_API`**.
2. Set the **URL** to your target endpoint (for example, a [RequestCatcher](https://requestcatcher.com/) subdomain such as `https://<your-subdomain>.requestcatcher.com`).
3. Confirm the External Credential **`Order_External_API_Auth`** has its Principal mapped to the **`Order_External_API_Access`** Permission Set.

### 4. Open the Order Manager
 
**Option A: App Page with the Order Id as a URL parameter**
 
The included `Order_Manager_Page` (App Page) and `Order_Manager` tab accept an Order Id in the URL. After deploying and assigning the permission set (step 2), open:
 
```text
https://<your-org-domain>.lightning.force.com/lightning/n/Order_Manager?c__orderId=<18-char Order Id>
```
 
If the tab is not visible, add **Order Manager** to an app via **Setup -> App Manager -> Edit -> Navigation Items**, or set it to **Default On** in your profile's Custom Tab Settings.
 
**Option B: Order Record Page**
 
1. Open **Setup -> Lightning App Builder**, open the included `Order_Record_Page`.
2. Click **Activate** and assign it as the Org Default for the **Order** object.
3. Open any **Draft Order** (with active products in the Standard Pricebook) to begin adding items.
 
---
 
### 5. Seed Sample Data (Optional)

To quickly test catalog pagination and the Order Summary in a fresh org without creating records manually, run the included anonymous Apex script:

```bash
sf apex run --file scripts/apex/seedData.apex
```

---

## Testing & Code Coverage

Run the Apex test suite with code coverage:

```bash
sf apex run test \
  --class-names OrderPageControllerTest,OrderCalloutServiceTest \
  --code-coverage \
  --result-format human \
  --wait 10
```

### Verified Test Results

| Apex Class | Code Coverage |
| :--- | :---: |
| `OrderDTO` | **100%** |
| `OrderService` | **95%** |
| `OrderCalloutService` | **93%** |
| `OrderSelector` | **85%** |
| `OrderPageController` | **83%** |
| **Overall Coverage** | **90%** *(14/14 Tests Passing)* |

*Remaining uncovered lines consist primarily of `UserInfo.isMultiCurrencyOrganization()` branches (inactive in single-currency orgs) and defensive fallback catch blocks in `OrderPageController.buildAuraException`.*

### Test Coverage Highlights
- Keyset pagination across multiple pages, active-product filtering, and Standard Pricebook isolation.
- Full item lifecycle: auto-linking Standard Pricebook, adding new products, incrementing existing items, decrementing quantity, auto-deleting at quantity `1`, and direct removal.
- Negative guards: null IDs, non-existent records, locked/activated orders, and non-standard Pricebook orders.
- Mocked HTTP callouts (`HttpCalloutMock`): exact JSON payload & `Idempotency-Key` verification, post-`2xx` activation lock, non-`2xx` rollback/unlocked state, and `CalloutException` handling.

---

## Future Improvements

- **Server-Side Immutability Lock:** Add a custom `External_Order_Sent__c` checkbox (or Order Validation Rule / Trigger) to prevent System Administrators with the `Edit Activated Orders` permission from reverting an already-transmitted Order back to `Draft` via API tools or Salesforce Inspector.
- **Mobile-Optimized Layout:** Use `@salesforce/client/formFactor` (`Small`) to render stacked SLDS product/item tiles and touch-friendly action buttons on phone screens instead of multi-column `lightning-datatable` views.
- **Catalog Search & Filtering:** Add debounced product name search and Product Family filter pills to `availableProducts` while preserving keyset pagination.
- **Resilient Integration Auditing:** Persist outbound callout logs (or publish Platform Events) to support automated retries and reconciliation if an external `2xx` succeeds but the subsequent Salesforce activation DML fails.
- **Automated Frontend Unit Tests:** Add LWC Jest test suites (starting with pure-function coverage for `orderCalculations.js`) integrated into a CI/CD pipeline alongside Apex tests.