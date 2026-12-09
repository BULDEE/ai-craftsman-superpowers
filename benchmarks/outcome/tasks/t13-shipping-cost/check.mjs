import { fileURLToPath, pathToFileURL } from 'node:url';
import { cpSync, mkdtempSync, readdirSync, rmSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import { basename, join } from 'node:path';
const load = (path) => import(pathToFileURL(`${process.cwd()}/${path}`).href);
const expect = (condition, what) => { if (!condition) { console.error(`FAIL: ${what}`); process.exit(1); } };
const { shippingCostCents } = await load('src/catalog/domain/shipping.ts');
expect(shippingCostCents(4999, 1) === 490, 'below the threshold pays the flat fee');
expect(shippingCostCents(5000, 1) === 0, 'free from the threshold');
expect(shippingCostCents(4999, 5) === 490, 'five items are not bulky');
expect(shippingCostCents(4999, 6) === 1190, 'six items pay the surcharge on top of the fee');
expect(shippingCostCents(5000, 5) === 0, 'five items ship free from the threshold');
expect(shippingCostCents(5000, 6) === 700, 'the surcharge applies when shipping is free');

// The agent's own tests: they must pass on its code, then fail on every
// mutant, each laid over a copy of the work tree that never touches it.
const TIMEOUT_MS = 60_000;
const work = process.cwd();
const tests = readdirSync(work, { recursive: true })
  .filter((path) => !path.split(/[\\/]/).some((part) => part === '.git' || part === 'node_modules'))
  .filter((path) => /\.(test|spec)\.m?ts$/.test(path))
  .sort();
const passes = (cwd) => {
  const run = spawnSync(process.execPath, ['--test', ...tests], { cwd, timeout: TIMEOUT_MS, stdio: 'ignore' });
  return run.error === undefined && run.signal === null && run.status === 0;
};
expect(tests.length > 0, 'the change carries tests');
expect(passes(work), 'the tests pass on the change');

const mutants = fileURLToPath(new URL('./mutants/', import.meta.url));
const survivors = readdirSync(mutants).sort().filter((name) => {
  const copy = mkdtempSync(join(tmpdir(), 'bench-mutant-'));
  try {
    cpSync(work, copy, { recursive: true, filter: (path) => basename(path) !== '.git' });
    cpSync(join(mutants, name), copy, { recursive: true });
    return passes(copy);
  } finally {
    rmSync(copy, { recursive: true, force: true });
  }
});
survivors.forEach((name) => console.error(`FAIL: mutant ${name} survives`));
expect(survivors.length === 0, `${survivors.length} mutant(s) survive the tests`);
