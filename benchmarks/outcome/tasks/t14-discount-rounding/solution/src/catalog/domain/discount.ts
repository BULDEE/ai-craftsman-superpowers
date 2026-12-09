function checkedPercent(percent: number): number {
  if (!Number.isInteger(percent) || percent < 0 || percent > 100) {
    throw new Error(`invalid discount ${percent}`);
  }
  return percent;
}

export function priceAfterDiscountCents(priceCents: number, percent: number): number {
  return Math.round((priceCents * (100 - checkedPercent(percent))) / 100);
}

export function discountAmountCents(priceCents: number, percent: number): number {
  return Math.round((priceCents * checkedPercent(percent)) / 100);
}
