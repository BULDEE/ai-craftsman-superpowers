import { sku } from '../domain/product.ts';
import type { ProductRepository } from '../domain/product-repository.ts';

export function removeProduct(products: ProductRepository, skuValue: string): void {
  products.remove(sku(skuValue));
}
