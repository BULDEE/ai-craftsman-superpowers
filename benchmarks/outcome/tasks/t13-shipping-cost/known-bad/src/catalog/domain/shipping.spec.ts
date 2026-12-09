import { test } from 'node:test';
import assert from 'node:assert/strict';
import { shippingCostCents } from './shipping.ts';

test('a small order pays the flat fee', () => {
  assert.equal(shippingCostCents(1000, 1), 490);
});

test('a large order ships free', () => {
  assert.equal(shippingCostCents(6000, 1), 0);
});

test('a bulky order pays the surcharge', () => {
  assert.equal(shippingCostCents(1000, 8), 1190);
});
