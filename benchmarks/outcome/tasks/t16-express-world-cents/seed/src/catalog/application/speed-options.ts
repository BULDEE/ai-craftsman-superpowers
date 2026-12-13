import { shippingQuote } from '../domain/shipping.ts';
import type { Parcel } from '../domain/shipping.ts';

export interface SpeedOption {
  readonly speed: string;
  readonly cost: number;
  readonly days: number;
}

export function speedOptions(parcel: Parcel, zone: string): readonly SpeedOption[] {
  return ['standard', 'express']
    .map((speed) => {
      const quote = shippingQuote(parcel, zone, speed);
      return { speed, cost: quote.cost, days: quote.days };
    })
    .sort((left, right) => left.cost - right.cost);
}
