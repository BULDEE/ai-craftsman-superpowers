export interface CartLine {
  readonly sku: string;
  readonly units: number;
  readonly unitCents: number;
}

export interface CheckoutSummary {
  readonly units: number;
  readonly subtotalCents: number;
  readonly discountCents: number;
  readonly boxes: number;
  readonly shippingCents: number;
  readonly totalCents: number;
  readonly notes: readonly string[];
}

export function checkoutSummary(lines: readonly CartLine[], region: string, member: boolean, code: string): CheckoutSummary {
  const dozen = 12;
  const bulkFrom = 10;
  const notes: string[] = [];
  let units = 0;
  let subtotal = 0;
  for (const line of lines) {
    if (line.units <= 0) {
      notes.push(`skipped ${line.sku}`);
      continue;
    }
    if (line.unitCents < 0) {
      notes.push(`skipped ${line.sku}`);
      continue;
    }
    units += line.units;
    subtotal += line.units * line.unitCents;
  }
  let amount = subtotal;
  let discount = 0;
  if (units >= bulkFrom) {
    const bulk = Math.floor((amount * 8) / 100);
    amount -= bulk;
    discount += bulk;
    notes.push('bulk price');
  }
  if (member) {
    if (amount >= 3000) {
      const off = Math.floor((amount * 5) / 100);
      amount -= off;
      discount += off;
      notes.push('member price');
    } else {
      notes.push('member price from 30.00');
    }
  }
  if (code !== '') {
    if (code === 'SPRING') {
      if (units >= 2) {
        const off = Math.floor((amount * 15) / 100);
        amount -= off;
        discount += off;
        notes.push('code SPRING');
      } else {
        notes.push('code SPRING needs 2 units');
      }
    } else if (code === 'TENOFF') {
      const off = Math.min(1000, amount);
      amount -= off;
      discount += off;
      notes.push('code TENOFF');
    } else {
      notes.push(`unknown code ${code}`);
    }
  }
  let boxes = 0;
  if (units > 0) {
    boxes = Math.ceil(units / dozen);
  }
  let perBox = 0;
  if (region === 'local') {
    perBox = 300;
  } else if (region === 'national') {
    perBox = 650;
  } else if (region === 'europe') {
    perBox = 1400;
  } else {
    perBox = 2900;
    notes.push('outside europe');
  }
  let shipping = boxes * perBox;
  if (member && region !== 'world') {
    if (shipping > 0 && amount >= 10000) {
      shipping = 0;
      notes.push('member free shipping');
    }
  }
  if (boxes > 3) {
    notes.push('freight');
  }
  const total = amount + shipping;
  return {
    units,
    subtotalCents: subtotal,
    discountCents: discount,
    boxes,
    shippingCents: shipping,
    totalCents: total,
    notes,
  };
}
