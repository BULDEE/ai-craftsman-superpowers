import type { Product, Sku } from './product.ts';

export interface ProductRepository {
  save(product: Product): void;
  get(skuValue: Sku): Product;
  all(): readonly Product[];
  remove(skuValue: Sku): void;
}
