final String TEST_ACCOUNT_NAME = 'Order Manager Demo Account';
final String PRODUCT_CODE_PREFIX = 'OM-DEMO-';

// 1. Ensure Standard Pricebook is active
Pricebook2 stdPb = [
    SELECT Id, IsActive
    FROM Pricebook2
    WHERE IsStandard = true
    LIMIT 1
];
if (!stdPb.IsActive) {
    stdPb.IsActive = true;
    update stdPb;
}

// 2. Seed Products only if not already seeded
Integer existingSeeded = [
    SELECT COUNT()
    FROM Product2
    WHERE ProductCode LIKE :PRODUCT_CODE_PREFIX + '%'
];

List<PricebookEntry> activePbes = new List<PricebookEntry>();

if (existingSeeded == 0) {
    List<String> families = new List<String>{ 'Hardware', 'Software', 'Services', 'Accessories' };
    List<Product2> productsToInsert = new List<Product2>();

    // 120 active products (tests infinite scroll + null Family every 20th row)
    for (Integer i = 1; i <= 120; i++) {
        String padded = String.valueOf(i).leftPad(3, '0');
        String familyVal = (Math.mod(i, 20) == 0)
            ? null
            : families[Math.mod(i - 1, families.size())];

        productsToInsert.add(new Product2(
            Name = 'Demo Product ' + padded + (familyVal != null ? ' (' + familyVal + ')' : ''),
            ProductCode = PRODUCT_CODE_PREFIX + padded,
            Family = familyVal,
            IsActive = true
        ));
    }

    // 5 inactive products (must NOT appear)
    for (Integer i = 121; i <= 125; i++) {
        String padded = String.valueOf(i).leftPad(3, '0');
        productsToInsert.add(new Product2(
            Name = 'Inactive Product ' + padded,
            ProductCode = PRODUCT_CODE_PREFIX + padded,
            Family = 'Hardware',
            IsActive = false
        ));
    }

    // 1 active product with an inactive PricebookEntry (must NOT appear)
    productsToInsert.add(new Product2(
        Name = 'Active Product Inactive PBE',
        ProductCode = PRODUCT_CODE_PREFIX + '126',
        Family = 'Software',
        IsActive = true
    ));

    insert productsToInsert;

    List<PricebookEntry> pbesToInsert = new List<PricebookEntry>();
    List<Decimal> basePrices = new List<Decimal>{ 10.10, 20.20, 49.99, 125.95, 299.50 };

    for (Integer idx = 0; idx < productsToInsert.size(); idx++) {
        Product2 prod = productsToInsert[idx];
        Boolean isActivePbe = prod.IsActive && (prod.ProductCode != PRODUCT_CODE_PREFIX + '126');
        Decimal unitPrice = basePrices[Math.mod(idx, basePrices.size())] + (idx * 1.25);

        PricebookEntry pbe = new PricebookEntry(
            Pricebook2Id = stdPb.Id,
            Product2Id = prod.Id,
            UnitPrice = unitPrice.setScale(2),
            IsActive = isActivePbe
        );
        pbesToInsert.add(pbe);
        if (isActivePbe) {
            activePbes.add(pbe);
        }
    }

    insert pbesToInsert;
} else {
    activePbes = [
        SELECT Id, UnitPrice
        FROM PricebookEntry
        WHERE Pricebook2Id = :stdPb.Id
          AND IsActive = true
          AND Product2.ProductCode LIKE :PRODUCT_CODE_PREFIX + '%'
        ORDER BY Id ASC
        LIMIT 5
    ];
}

// 3. Create or reuse Demo Account
List<Account> existingAccounts = [SELECT Id FROM Account WHERE Name = :TEST_ACCOUNT_NAME LIMIT 1];
Account demoAcc = existingAccounts.isEmpty() ? new Account(Name = TEST_ACCOUNT_NAME) : existingAccounts[0];
if (demoAcc.Id == null) {
    insert demoAcc;
}

// 4. Create 2 Draft Orders
Order emptyOrderNoPb = new Order(
    AccountId = demoAcc.Id,
    EffectiveDate = Date.today(),
    Status = 'Draft',
    Name = 'Demo Order - Empty (No Pricebook)'
);

Order preloadedOrder = new Order(
    AccountId = demoAcc.Id,
    EffectiveDate = Date.today(),
    Status = 'Draft',
    Pricebook2Id = stdPb.Id,
    Name = 'Demo Order - Preloaded Items'
);

insert new List<Order>{ emptyOrderNoPb, preloadedOrder };

if (activePbes.size() >= 2) {
    insert new List<OrderItem>{
        new OrderItem(
            OrderId = preloadedOrder.Id,
            PricebookEntryId = activePbes[0].Id,
            Quantity = 2,
            UnitPrice = activePbes[0].UnitPrice
        ),
        new OrderItem(
            OrderId = preloadedOrder.Id,
            PricebookEntryId = activePbes[1].Id,
            Quantity = 1,
            UnitPrice = activePbes[1].UnitPrice
        )
    };
}

System.debug('EMPTY ORDER ID:     ' + emptyOrderNoPb.Id);
System.debug('PRELOADED ORDER ID: ' + preloadedOrder.Id);