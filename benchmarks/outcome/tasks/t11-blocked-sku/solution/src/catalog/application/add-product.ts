import { createProduct, sku } from '../domain/product.ts';
import type { Product, Sku } from '../domain/product.ts';
import type { ProductRepository } from '../domain/product-repository.ts';

export interface AddProductCommand {
  readonly sku: string;
  readonly name: string;
  readonly priceCents: number;
  readonly stock: number;
}

export type BlockedSkuPolicy = (skuValue: Sku) => boolean;

export function addProduct(products: ProductRepository, command: AddProductCommand, isBlocked: BlockedSkuPolicy): Product {
  const skuValue = sku(command.sku);
  if (isBlocked(skuValue)) {
    throw new Error('blocked sku');
  }
  const product = createProduct(skuValue, command.name, command.priceCents, command.stock);
  products.save(product);
  return product;
}
