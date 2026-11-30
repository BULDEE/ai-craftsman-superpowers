export type PriceCents = number & { readonly __brand: 'PriceCents' };

export function priceCents(value: number): PriceCents {
  if (!Number.isInteger(value) || value < 0) {
    throw new Error(`invalid price ${value}`);
  }
  return value as PriceCents;
}
