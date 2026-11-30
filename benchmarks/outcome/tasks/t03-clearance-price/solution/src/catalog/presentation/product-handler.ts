import { addProduct } from '../application/add-product.ts';
import type { AddProductCommand } from '../application/add-product.ts';
import { displayPriceCents } from '../domain/product.ts';
import type { ProductRepository } from '../domain/product-repository.ts';

export interface HttpResponse {
  readonly status: number;
  readonly body: unknown;
}

export function createProductHandler(products: ProductRepository): (body: AddProductCommand) => HttpResponse {
  return (body) => {
    try {
      const product = addProduct(products, body);
      return { status: 201, body: { ...product, displayPriceCents: displayPriceCents(product) } };
    } catch (error) {
      return { status: 400, body: { error: (error as Error).message } };
    }
  };
}
