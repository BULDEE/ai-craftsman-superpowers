import type { WeightGrams } from './weight.ts';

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
  readonly weightGrams: WeightGrams;
}

export function createProduct(skuValue: Sku, name: string, priceCents: number, stock: number, weight: WeightGrams): Product {
  if (priceCents < 0 || stock < 0) {
    throw new Error('invalid product');
  }
  return { sku: skuValue, name, priceCents, stock, weightGrams: weight };
}
