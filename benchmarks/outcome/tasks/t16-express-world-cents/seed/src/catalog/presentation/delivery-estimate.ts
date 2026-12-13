import { quoteDelivery } from '../application/quote-delivery.ts';
import type { DeliveryRequest } from '../application/quote-delivery.ts';

export function deliveryEstimate(request: DeliveryRequest): string {
  const { quote } = quoteDelivery(request);
  if (quote.days === 0) {
    return 'No delivery';
  }
  return quote.days === 1 ? 'Arrives tomorrow' : `Arrives in ${quote.days} days`;
}
