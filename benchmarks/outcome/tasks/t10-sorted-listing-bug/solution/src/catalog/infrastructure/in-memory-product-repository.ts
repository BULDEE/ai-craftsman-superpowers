import type { Product, Sku } from '../domain/product.ts';
import type { ProductRepository } from '../domain/product-repository.ts';

export class InMemoryProductRepository implements ProductRepository {
  private readonly products = new Map<Sku, Product>();

  save(product: Product): void {
    this.products.set(product.sku, product);
  }

  get(skuValue: Sku): Product {
    const product = this.products.get(skuValue);
    if (product === undefined) {
      throw new Error(`no product ${skuValue}`);
    }
    return product;
  }

  all(): readonly Product[] {
    return [...this.products.values()].sort((left, right) => left.sku.localeCompare(right.sku));
  }
}
