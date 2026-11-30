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
}

export function createProduct(skuValue: Sku, name: string, priceCents: number, stock: number): Product {
  if (priceCents < 0 || stock < 0) {
    throw new Error('invalid product');
  }
  const trimmed = name.trim();
  if (trimmed.length < 1 || trimmed.length > 80) {
    throw new Error('a product name is 1 to 80 characters');
  }
  return { sku: skuValue, name: trimmed, priceCents, stock };
}
