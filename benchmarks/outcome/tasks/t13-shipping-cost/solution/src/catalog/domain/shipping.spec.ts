import { test } from 'node:test';
import assert from 'node:assert/strict';
import { shippingCostCents } from './shipping.ts';

test('below the free threshold pays the flat fee', () => {
  assert.equal(shippingCostCents(4999, 1), 490);
});

test('from the free threshold shipping is free', () => {
  assert.equal(shippingCostCents(5000, 1), 0);
});

test('five items are not bulky', () => {
  assert.equal(shippingCostCents(4999, 5), 490);
  assert.equal(shippingCostCents(5000, 5), 0);
});

test('six items pay the bulky surcharge on top of the flat fee', () => {
  assert.equal(shippingCostCents(4999, 6), 1190);
});

test('the bulky surcharge applies even when shipping is free', () => {
  assert.equal(shippingCostCents(5000, 6), 700);
});
