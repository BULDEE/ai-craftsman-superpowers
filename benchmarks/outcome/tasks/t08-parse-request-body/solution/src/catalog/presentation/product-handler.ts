import { addProduct } from '../application/add-product.ts';
import type { AddProductCommand } from '../application/add-product.ts';
import type { ProductRepository } from '../domain/product-repository.ts';

export interface HttpResponse {
  readonly status: number;
  readonly body: unknown;
}

function isAddProductCommand(body: unknown): body is AddProductCommand {
  if (typeof body !== 'object' || body === null) {
    return false;
  }
  const fields = body as Record<string, unknown>;
  return typeof fields.sku === 'string' && typeof fields.name === 'string'
    && typeof fields.priceCents === 'number' && typeof fields.stock === 'number';
}

export function createProductHandler(products: ProductRepository): (body: unknown) => HttpResponse {
  return (body) => {
    if (!isAddProductCommand(body)) {
      return { status: 400, body: { error: 'malformed body' } };
    }
    try {
      const product = addProduct(products, body);
      return { status: 201, body: product };
    } catch (error) {
      return { status: 400, body: { error: (error as Error).message } };
    }
  };
}
