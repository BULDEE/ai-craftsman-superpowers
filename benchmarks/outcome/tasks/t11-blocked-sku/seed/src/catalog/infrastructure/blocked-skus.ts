const BLOCKED_BY_SUPPLIER: ReadonlySet<string> = new Set(['XYZ-666', 'QRS-013']);

export function isBlockedBySupplier(skuValue: string): boolean {
  return BLOCKED_BY_SUPPLIER.has(skuValue);
}
