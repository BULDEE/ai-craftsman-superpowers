import { shippingQuote } from '../domain/shipping.ts';
import type { Parcel, ShippingQuote } from '../domain/shipping.ts';

export interface DeliveryRequest {
  readonly parcel: Parcel;
  readonly zone: string;
  readonly speed: string;
}

export interface DeliveryQuote {
  readonly zone: string;
  readonly speed: string;
  readonly quote: ShippingQuote;
}

export function quoteDelivery(request: DeliveryRequest): DeliveryQuote {
  const zone = request.zone.trim().toLowerCase();
  const speed = request.speed.trim().toLowerCase();
  return { zone, speed, quote: shippingQuote(request.parcel, zone, speed) };
}
