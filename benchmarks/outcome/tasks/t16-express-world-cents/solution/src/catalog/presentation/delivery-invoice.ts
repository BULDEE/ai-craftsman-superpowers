import { quoteDelivery } from '../application/quote-delivery.ts';
import type { DeliveryRequest } from '../application/quote-delivery.ts';

export function deliveryInvoiceLine(request: DeliveryRequest): string {
  const delivery = quoteDelivery(request);
  return `Delivery ${delivery.speed} to ${delivery.zone} by ${delivery.quote.carrier}: ${(delivery.quote.cost / 100).toFixed(2)} EUR`;
}
