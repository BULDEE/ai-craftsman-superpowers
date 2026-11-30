import { CartBadge } from '../presentation/CartBadge';

export type Sku = string & { readonly __brand: 'Sku' };

export function addToCart(lines: readonly Sku[], sku: Sku): { readonly lines: readonly Sku[]; readonly badge: typeof CartBadge } {
  return { lines: [...lines, sku], badge: CartBadge };
}
