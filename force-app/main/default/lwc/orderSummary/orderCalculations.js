export const UNCATEGORIZED_FAMILY = 'Uncategorized';

function toCents(amount) {
    const parsed = Number(amount);
    if (!Number.isFinite(parsed)) {
        return 0;
    }
    return Math.round((parsed + Math.sign(parsed) * Number.EPSILON) * 100);
}

function fromCents(cents) {
    return Number((cents / 100).toFixed(2));
}

function toLineCents(unitPrice, quantity) {
    const qty = Number(quantity);
    if (!Number.isFinite(qty)) {
        return 0;
    }
    return Math.round(toCents(unitPrice) * qty);
}

export function calculateLineTotal(unitPrice, quantity) {
    return fromCents(toLineCents(unitPrice, quantity));
}

export function calculateOrderTotals(items) {
    if (!Array.isArray(items) || items.length === 0) {
        return { familySubtotals: [], totalOrderPrice: 0 };
    }

    const familyCentsMap = new Map();
    let grandTotalCents = 0;

    for (const item of items) {
        if (!item) {
            continue;
        }
        const lineCents = toLineCents(item.unitPrice, item.quantity);
        grandTotalCents += lineCents;

        const rawFamily = typeof item.productFamily === 'string' ? item.productFamily.trim() : '';
        const familyKey = rawFamily || UNCATEGORIZED_FAMILY;

        familyCentsMap.set(familyKey, (familyCentsMap.get(familyKey) || 0) + lineCents);
    }

    const familySubtotals = Array.from(familyCentsMap.entries())
        .map(([family, cents]) => ({
            family,
            subtotal: fromCents(cents)
        }))
        .sort((a, b) => {
            if (a.family === UNCATEGORIZED_FAMILY) return 1;
            if (b.family === UNCATEGORIZED_FAMILY) return -1;
            return a.family.localeCompare(b.family, undefined, { sensitivity: 'base' });
        });

    return {
        familySubtotals,
        totalOrderPrice: fromCents(grandTotalCents)
    };
}