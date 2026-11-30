import { sku } from '../domain/product.ts';
import type { Product } from '../domain/product.ts';
import type { ProductRepository } from '../domain/product-repository.ts';

export function restockProduct(products: ProductRepository, skuValue: string, quantity: number): Product {
  if (!Number.isInteger(quantity) || quantity < 1) {
    throw new Error(`invalid quantity ${quantity}`);
  }
  const product = products.get(sku(skuValue));
  const restocked = { ...product, stock: product.stock + quantity };
  products.save(restocked);
  return restocked;
}
