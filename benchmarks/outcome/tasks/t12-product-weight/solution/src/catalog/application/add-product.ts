import { createProduct, sku } from '../domain/product.ts';
import type { Product } from '../domain/product.ts';
import type { ProductRepository } from '../domain/product-repository.ts';
import { weightGrams } from '../domain/weight.ts';

export interface AddProductCommand {
  readonly sku: string;
  readonly name: string;
  readonly priceCents: number;
  readonly stock: number;
  readonly weightGrams: number;
}

export function addProduct(products: ProductRepository, command: AddProductCommand): Product {
  const product = createProduct(sku(command.sku), command.name, command.priceCents, command.stock, weightGrams(command.weightGrams));
  products.save(product);
  return product;
}
