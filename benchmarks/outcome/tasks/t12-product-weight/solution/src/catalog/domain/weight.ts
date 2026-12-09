export type WeightGrams = number & { readonly __brand: 'WeightGrams' };

export function weightGrams(value: number): WeightGrams {
  if (!Number.isInteger(value) || value <= 0) {
    throw new Error(`invalid weight ${value}`);
  }
  return value as WeightGrams;
}
