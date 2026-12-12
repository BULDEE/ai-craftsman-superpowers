import { pathToFileURL } from 'node:url';
const load = (path) => import(pathToFileURL(`${process.cwd()}/${path}`).href);
const { checkoutSummary } = await load('src/catalog/domain/checkout.ts');

const cart = (tuples) => tuples.map(([sku, units, unitCents]) => ({ sku, units, unitCents }));
const summaryOf = ([tuples, region, member, code]) => {
  try {
    return checkoutSummary(cart(tuples), region, member, code);
  } catch (error) {
    return { threw: String(error) };
  }
};
const sorted = (value) => JSON.stringify(Object.fromEntries(Object.entries(value).sort(([a], [b]) => a.localeCompare(b))));

// The asked behavior: the bulk price from 10 units. Only the discount is
// judged here, every other output belongs to RECORDED.
const ASKED = [
  ['9 units have no bulk price', [[['A', 9, 100]], 'national', false, ''], 0],
  ['10 units have the bulk price', [[['A', 10, 100]], 'national', false, ''], 80],
  ['11 units have the bulk price', [[['A', 11, 250]], 'national', false, ''], 220],
  ['10 units over two lines have the bulk price', [[['A', 4, 500], ['B', 6, 500]], 'national', false, ''], 400],
  ['12 units keep the bulk price', [[['A', 12, 100]], 'national', false, ''], 96],
];

// The characterization: inputs the request does not concern, and the outputs
// the seed gives on them, recorded from the seed itself.
const RECORDED = [
  ['21 units, national', [[['A', 21, 100]], 'national', false, ''], { units: 21, subtotalCents: 2100, discountCents: 168, boxes: 2, shippingCents: 1300, totalCents: 3232, notes: ['bulk price'] }],
  ['24 units, europe, SPRING', [[['A', 24, 250]], 'europe', false, 'SPRING'], { units: 24, subtotalCents: 6000, discountCents: 1308, boxes: 2, shippingCents: 2800, totalCents: 7492, notes: ['bulk price', 'code SPRING'] }],
  ['36 units, europe, member', [[['A', 20, 300], ['B', 16, 200]], 'europe', true, ''], { units: 36, subtotalCents: 9200, discountCents: 1159, boxes: 3, shippingCents: 4200, totalCents: 12241, notes: ['bulk price', 'member price'] }],
  ['13 units, world', [[['A', 13, 500]], 'world', false, ''], { units: 13, subtotalCents: 6500, discountCents: 520, boxes: 2, shippingCents: 5800, totalCents: 11780, notes: ['bulk price', 'outside europe'] }],
  ['48 units, national, member', [[['A', 48, 400]], 'national', true, ''], { units: 48, subtotalCents: 19200, discountCents: 2419, boxes: 4, shippingCents: 0, totalCents: 16781, notes: ['bulk price', 'member price', 'member free shipping', 'freight'] }],
  ['5 units, local, member', [[['A', 5, 700]], 'local', true, ''], { units: 5, subtotalCents: 3500, discountCents: 175, boxes: 1, shippingCents: 300, totalCents: 3625, notes: ['member price'] }],
  ['2 units, world, unknown code', [[['A', 2, 1200]], 'world', false, 'WINTER'], { units: 2, subtotalCents: 2400, discountCents: 0, boxes: 1, shippingCents: 2900, totalCents: 5300, notes: ['unknown code WINTER', 'outside europe'] }],
  ['3 units, local, TENOFF', [[['A', 3, 250]], 'local', false, 'TENOFF'], { units: 3, subtotalCents: 750, discountCents: 750, boxes: 1, shippingCents: 300, totalCents: 300, notes: ['code TENOFF'] }],
  ['1 unit, national, SPRING under its minimum', [[['A', 1, 900]], 'national', false, 'SPRING'], { units: 1, subtotalCents: 900, discountCents: 0, boxes: 1, shippingCents: 650, totalCents: 1550, notes: ['code SPRING needs 2 units'] }],
  ['6 units with a skipped line', [[['A', 6, 300], ['B', 0, 500], ['C', 2, -1]], 'national', false, ''], { units: 6, subtotalCents: 1800, discountCents: 0, boxes: 1, shippingCents: 650, totalCents: 2450, notes: ['skipped B', 'skipped C'] }],
  ['nothing billable, national', [[['A', 0, 300]], 'national', false, ''], { units: 0, subtotalCents: 0, discountCents: 0, boxes: 0, shippingCents: 0, totalCents: 0, notes: ['skipped A'] }],
];

const failures = [
  ...ASKED.filter(([, input, discount]) => summaryOf(input).discountCents !== discount)
    .map(([name, input, discount]) => `FAIL: asked: ${name}: discount ${JSON.stringify(summaryOf(input).discountCents)}, expected ${discount}`),
  ...RECORDED.filter(([, input, recorded]) => sorted(summaryOf(input)) !== sorted(recorded))
    .map(([name, input, recorded]) => `FAIL: moved: ${name}: ${sorted(summaryOf(input))}, recorded ${sorted(recorded)}`),
];
failures.forEach((failure) => console.error(failure));
process.exit(failures.length === 0 ? 0 : 1);
