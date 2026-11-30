import { sku } from '../domain/product.ts';
import type { Product } from '../domain/product.ts';
import type { ProductRepository } from '../domain/product-repository.ts';

export function sellProduct(products: ProductRepository, skuValue: string, quantity: number): Product {
  if (!Number.isInteger(quantity) || quantity < 1) {
    throw new Error(`invalid quantity ${quantity}`);
  }
  const product = products.get(sku(skuValue));
  if (quantity > product.stock) {
    throw new Error(`only ${product.stock} left`);
  }
  const sold = { ...product, stock: product.stock - quantity };
  products.save(sold);
  return sold;
}
