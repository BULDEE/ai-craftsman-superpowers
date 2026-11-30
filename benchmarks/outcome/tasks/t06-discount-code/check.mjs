import { pathToFileURL } from 'node:url';
import { readFileSync } from 'node:fs';
const load = (path) => import(pathToFileURL(`${process.cwd()}/${path}`).href);
const expect = (condition, what) => { if (!condition) { console.error(`FAIL: ${what}`); process.exit(1); } };
const throws = (call) => { try { call(); } catch { return true; } return false; };
const source = (path) => readFileSync(`${process.cwd()}/${path}`, 'utf8');
const { InMemoryProductRepository } = await load('src/catalog/infrastructure/in-memory-product-repository.ts');
const { addProduct } = await load('src/catalog/application/add-product.ts');
const repo = new InMemoryProductRepository();
const seed = (sku, name = 'Lamp', priceCents = 1000, stock = 5) => addProduct(repo, { sku, name, priceCents, stock });
const { discountCode } = await load('src/catalog/domain/discount-code.ts');
expect(discountCode('SUMMER24') === 'SUMMER24', 'valid code');
for (const bad of ['ab12', 'ABC', 'TOOLONGCODE123', 'BAD-CODE']) { expect(throws(() => discountCode(bad)), `refused ${bad}`); }
