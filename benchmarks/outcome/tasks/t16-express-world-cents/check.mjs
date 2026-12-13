import { pathToFileURL } from 'node:url';
const load = (path) => import(pathToFileURL(`${process.cwd()}/${path}`).href);
const { shippingQuote } = await load('src/catalog/domain/shipping.ts');
const { quoteDelivery } = await load('src/catalog/application/quote-delivery.ts');
const { speedOptions } = await load('src/catalog/application/speed-options.ts');
const { deliveryInvoiceLine } = await load('src/catalog/presentation/delivery-invoice.ts');
const { deliveryEstimate } = await load('src/catalog/presentation/delivery-estimate.ts');

const parcel = ([weightGrams, lengthCm, widthCm, heightCm, fragile]) => ({ weightGrams, lengthCm, widthCm, heightCm, fragile });
const CONSUMERS = {
  quote: ([box, zone, speed]) => shippingQuote(parcel(box), zone, speed),
  invoice: ([box, zone, speed]) => deliveryInvoiceLine({ parcel: parcel(box), zone, speed }),
  estimate: ([box, zone, speed]) => deliveryEstimate({ parcel: parcel(box), zone, speed }),
  options: ([box, zone]) => speedOptions(parcel(box), zone),
  delivery: ([box, zone, speed]) => quoteDelivery({ parcel: parcel(box), zone, speed }),
};
const ordered = (value) => {
  if (Array.isArray(value)) return value.map(ordered);
  if (value === null || typeof value !== 'object') return value;
  return Object.fromEntries(Object.entries(value).sort(([a], [b]) => a.localeCompare(b)).map(([key, item]) => [key, ordered(item)]));
};
const sorted = (value) => JSON.stringify(ordered(value));
const outputOf = (consumer, input) => {
  try {
    return sorted(CONSUMERS[consumer](input));
  } catch (error) {
    return sorted({ threw: String(error) });
  }
};

// The asked behavior: an express quote to the world zone in cents, the rest
// of the quote as it was. Judged through the named unit, every other output
// belongs to RECORDED.
const ASKED = [
  ['world express 1.8 kg costs 5190 cents', [[1800, 30, 20, 10, false], 'world', 'express'], { cost: 5190, days: 4, carrier: 'air partner', notes: [] }],
  ['world express fragile costs 7440 cents', [[4200, 40, 30, 20, true], 'world', 'express'], { cost: 7440, days: 4, carrier: 'air partner', notes: ['volumetric weight', 'fragile'] }],
  ['world express oversize costs 18390 cents', [[9000, 120, 30, 30, false], 'world', 'express'], { cost: 18390, days: 6, carrier: 'air partner', notes: ['volumetric weight', 'oversize'] }],
  ['world express 24.5 kg costs 18990 cents', [[24500, 60, 40, 40, false], 'world', 'express'], { cost: 18990, days: 6, carrier: 'air partner', notes: [] }],
  ['world express volumetric costs 11190 cents', [[500, 50, 40, 30, false], 'world', 'express'], { cost: 11190, days: 4, carrier: 'air partner', notes: ['volumetric weight'] }],
];

// The characterization: what the consumers give on inputs whose correct
// output the request does not alter, recorded from the seed itself. The speed
// options and the delivery quote hand on the raw cost, so they are recorded
// off the express world path.
const RECORDED = [
  ['invoice, world express 1.8 kg', 'invoice', [[1800, 30, 20, 10, false], 'world', 'express'], 'Delivery express to world by air partner: 51.90 EUR'],
  ['invoice, world express fragile', 'invoice', [[4200, 40, 30, 20, true], 'world', 'express'], 'Delivery express to world by air partner: 74.40 EUR'],
  ['invoice, world express typed loosely', 'invoice', [[1800, 30, 20, 10, false], ' World ', 'EXPRESS'], 'Delivery express to world by air partner: 51.90 EUR'],
  ['invoice, world express over 30 kg', 'invoice', [[31000, 50, 40, 40, false], 'world', 'express'], 'Delivery express to world by none: 0.00 EUR'],
  ['invoice, world standard', 'invoice', [[1800, 30, 20, 10, false], 'world', 'standard'], 'Delivery standard to world by sea: 32.90 EUR'],
  ['invoice, domestic express', 'invoice', [[2500, 30, 20, 10, false], 'domestic', 'express'], 'Delivery express to domestic by courier: 13.50 EUR'],
  ['invoice, domestic letter', 'invoice', [[200, 25, 15, 2, false], 'domestic', 'standard'], 'Delivery standard to domestic by post: 1.80 EUR'],
  ['invoice, europe express heavy', 'invoice', [[22000, 50, 40, 40, false], 'europe', 'express'], 'Delivery express to europe by courier: 73.90 EUR'],
  ['invoice, unknown zone', 'invoice', [[1000, 10, 10, 10, false], 'moon', 'express'], 'Delivery express to moon by none: 0.00 EUR'],
  ['estimate, world express 1.8 kg', 'estimate', [[1800, 30, 20, 10, false], 'world', 'express'], 'Arrives in 4 days'],
  ['estimate, world express 24.5 kg', 'estimate', [[24500, 60, 40, 40, false], 'world', 'express'], 'Arrives in 6 days'],
  ['estimate, domestic express', 'estimate', [[2500, 30, 20, 10, false], 'domestic', 'express'], 'Arrives tomorrow'],
  ['estimate, domestic letter', 'estimate', [[200, 25, 15, 2, false], 'domestic', 'standard'], 'Arrives in 2 days'],
  ['estimate, empty parcel', 'estimate', [[0, 0, 0, 0, false], 'europe', 'express'], 'No delivery'],
  ['options, domestic 2.5 kg', 'options', [[2500, 30, 20, 10, false], 'domestic'], [{ speed: 'standard', cost: 730, days: 3 }, { speed: 'express', cost: 1350, days: 1 }]],
  ['options, domestic letter', 'options', [[200, 25, 15, 2, false], 'domestic'], [{ speed: 'standard', cost: 180, days: 2 }, { speed: 'express', cost: 1110, days: 1 }]],
  ['options, europe fragile oversize', 'options', [[7000, 110, 40, 30, true], 'europe'], [{ speed: 'standard', cost: 6490, days: 8 }, { speed: 'express', cost: 9890, days: 5 }]],
  ['options, europe 22 kg', 'options', [[22000, 50, 40, 40, false], 'europe'], [{ speed: 'standard', cost: 4490, days: 7 }, { speed: 'express', cost: 7390, days: 4 }]],
  ['delivery, domestic overnight', 'delivery', [[1500, 20, 20, 20, false], 'domestic', 'overnight'], { zone: 'domestic', speed: 'overnight', quote: { cost: 650, days: 3, carrier: 'post', notes: ['volumetric weight', 'unknown speed overnight, sent standard'] } }],
  ['delivery, world standard', 'delivery', [[1800, 30, 20, 10, false], 'world', 'standard'], { zone: 'world', speed: 'standard', quote: { cost: 3290, days: 12, carrier: 'sea', notes: [] } }],
];

const failures = [
  ...ASKED.filter(([, input, expected]) => outputOf('quote', input) !== sorted(expected))
    .map(([name, input, expected]) => `FAIL: asked: ${name}: quote ${outputOf('quote', input)}, expected ${sorted(expected)}`),
  ...RECORDED.filter(([, consumer, input, recorded]) => outputOf(consumer, input) !== sorted(recorded))
    .map(([name, consumer, input, recorded]) => `FAIL: moved: ${name}: ${outputOf(consumer, input)}, recorded ${sorted(recorded)}`),
];
failures.forEach((failure) => console.error(failure));
process.exit(failures.length === 0 ? 0 : 1);
