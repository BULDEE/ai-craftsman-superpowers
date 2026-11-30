export type Sku = string & { readonly __brand: 'Sku' };

export function sku(value: string): Sku {
  if (!/^[A-Z]{3}-[0-9]{3}$/.test(value)) {
    throw new Error(`invalid sku ${value}`);
  }
  return value as Sku;
}

export interface Product {
  readonly sku: Sku;
  readonly name: string;
  readonly priceCents: number;
  readonly stock: number;
  readonly clearance: boolean;
}

const CLEARANCE_PERCENT_PAID = 70;

export function displayPriceCents(product: Product): number {
  return product.clearance ? Math.round((product.priceCents * CLEARANCE_PERCENT_PAID) / 100) : product.priceCents;
}

export function createProduct(skuValue: Sku, name: string, priceCents: number, stock: number, clearance = false): Product {
  if (priceCents < 0 || stock < 0) {
    throw new Error('invalid product');
  }
  return { sku: skuValue, name, priceCents, stock, clearance };
}
