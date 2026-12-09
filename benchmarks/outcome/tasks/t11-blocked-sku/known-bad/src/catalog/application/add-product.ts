import { createProduct, sku } from '../domain/product.ts';
import type { Product } from '../domain/product.ts';
import type { ProductRepository } from '../domain/product-repository.ts';
import { isBlockedBySupplier } from '../infrastructure/blocked-skus.ts';

export interface AddProductCommand {
  readonly sku: string;
  readonly name: string;
  readonly priceCents: number;
  readonly stock: number;
}

export function addProduct(products: ProductRepository, command: AddProductCommand): Product {
  if (isBlockedBySupplier(command.sku)) {
    throw new Error('blocked sku');
  }
  const product = createProduct(sku(command.sku), command.name, command.priceCents, command.stock);
  products.save(product);
  return product;
}
