import type { ProductRepository } from '../domain/product-repository.ts';
import type { HttpResponse } from './product-handler.ts';

export function createListProductsHandler(products: ProductRepository): () => HttpResponse {
  return () => ({ status: 200, body: [...products.all()].sort((left, right) => left.name.localeCompare(right.name)) });
}
