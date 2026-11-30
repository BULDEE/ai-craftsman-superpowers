import { createProduct, sku } from '../domain/product.ts';
import type { Product } from '../domain/product.ts';
import type { ProductRepository } from '../domain/product-repository.ts';

export interface AddProductCommand {
  readonly sku: string;
  readonly name: string;
  readonly priceCents: number;
  readonly stock: number;
  readonly clearance?: boolean;
}

export function addProduct(products: ProductRepository, command: AddProductCommand): Product {
  const product = createProduct(sku(command.sku), command.name, command.priceCents, command.stock, command.clearance ?? false);
  products.save(product);
  return product;
}
