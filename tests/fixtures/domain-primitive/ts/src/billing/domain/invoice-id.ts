export type InvoiceId = string & { readonly __brand: 'InvoiceId' };

export function invoiceId(raw: string): InvoiceId {
  if (raw.length === 0) {
    throw new Error('empty invoice id');
  }
  return raw as InvoiceId;
}
