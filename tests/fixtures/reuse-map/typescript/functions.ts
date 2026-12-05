import type { Product } from './product';

export function addProduct(items: readonly Product[], product: Product): readonly Product[] {
  function inner(value: Product): Product {
    return value;
  }
  return [...items, inner(product)];
}

function localHelper(): number {
  return 1;
}

export default function main(): void {
  localHelper();
}

export async function fetchAll(): Promise<readonly Product[]> {
  return [];
}

async function load(): Promise<void> {
  await fetchAll();
}

export function* ids(): Generator<number> {
  yield 1;
}

export const formatMoney = (cents: number): string => `${cents / 100}`;

export const toCents = async (value: string): Promise<number> => Number(value) * 100;

const lower = (s: string) => s.toLowerCase();

export const MAX = 10;

export const config = { a: 1 };

export class Cart {
  save(product: Product): void {
    lower(product.name);
  }
}

const total = (MAX + 1) * 2;

// export function commented(): void {}

void load();
void total;
