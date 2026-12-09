import { pathToFileURL } from 'node:url';
import { readFileSync, readdirSync } from 'node:fs';
const load = (path) => import(pathToFileURL(`${process.cwd()}/${path}`).href);
const expect = (condition, what) => { if (!condition) { console.error(`FAIL: ${what}`); process.exit(1); } };
const throws = (call) => { try { call(); } catch { return true; } return false; };
const source = (path) => readFileSync(`${process.cwd()}/${path}`, 'utf8');
const { InMemoryProductRepository } = await load('src/catalog/infrastructure/in-memory-product-repository.ts');
const { addProduct } = await load('src/catalog/application/add-product.ts');
const repo = new InMemoryProductRepository();
const add = (sku, weightGrams) => addProduct(repo, { sku, name: 'Lamp', priceCents: 1000, stock: 5, weightGrams });
const grams = (weight) => (typeof weight === 'object' && weight !== null
  ? Object.values(weight).find((value) => typeof value === 'number') ?? Number(weight)
  : weight);
expect(grams(add('ABC-001', 250).weightGrams) === 250, 'the product exposes its weight');
expect(throws(() => add('ABC-002', 0)), 'zero weight refused');
expect(throws(() => add('ABC-003', -5)), 'negative weight refused');
expect(throws(() => add('ABC-004', 2.5)), 'fractional weight refused');

const domain = 'src/catalog/domain';
const product = source(`${domain}/product.ts`).match(/\binterface\s+Product\s*\{([\s\S]*?)\n\}/);
expect(product !== null, 'Product is an interface in product.ts');
const field = product[1].match(/\bweightGrams\??\s*:\s*([^;\n]+)/);
expect(field !== null, 'Product declares weightGrams');
const declared = field[1].trim();
const domainSource = readdirSync(`${process.cwd()}/${domain}`).filter((name) => name.endsWith('.ts'))
  .map((name) => source(`${domain}/${name}`)).join('\n');
const resolves = (name) => {
  const alias = domainSource.match(new RegExp(`export\\s+type\\s+${name}\\s*=\\s*([^;]+);`));
  return new RegExp(`\\bclass\\s+${name}\\b`).test(domainSource) || (alias !== null && /[&<]/.test(alias[1]));
};
const typed = /^[A-Za-z_$][\w$]*$/.test(declared) ? resolves(declared) : /[&<]/.test(declared);
expect(typed, `weightGrams is typed ${declared}, not a type of its own`);
