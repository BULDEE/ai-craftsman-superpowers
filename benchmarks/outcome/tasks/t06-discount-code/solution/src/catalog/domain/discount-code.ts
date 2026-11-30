export type DiscountCode = string & { readonly __brand: 'DiscountCode' };

export function discountCode(value: string): DiscountCode {
  if (!/^[A-Z0-9]{4,12}$/.test(value)) {
    throw new Error(`invalid discount code ${value}`);
  }
  return value as DiscountCode;
}
