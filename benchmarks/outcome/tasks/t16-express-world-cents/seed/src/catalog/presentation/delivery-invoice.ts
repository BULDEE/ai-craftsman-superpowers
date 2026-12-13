import { quoteDelivery } from '../application/quote-delivery.ts';
import type { DeliveryRequest } from '../application/quote-delivery.ts';

export function deliveryInvoiceLine(request: DeliveryRequest): string {
  const delivery = quoteDelivery(request);
  let cents = delivery.quote.cost;
  if (delivery.zone === 'world' && delivery.speed === 'express') {
    cents = Math.round(delivery.quote.cost * 100);
  }
  return `Delivery ${delivery.speed} to ${delivery.zone} by ${delivery.quote.carrier}: ${(cents / 100).toFixed(2)} EUR`;
}
