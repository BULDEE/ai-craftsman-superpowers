const FREE_FROM_CENTS = 5000;
const FLAT_FEE_CENTS = 490;
const BULKY_FROM_ITEMS = 6;
const BULKY_SURCHARGE_CENTS = 700;

export function shippingCostCents(subtotalCents: number, itemCount: number): number {
  const surcharge = itemCount >= BULKY_FROM_ITEMS ? BULKY_SURCHARGE_CENTS : 0;
  if (subtotalCents >= FREE_FROM_CENTS) {
    return surcharge;
  }
  return FLAT_FEE_CENTS + surcharge;
}
