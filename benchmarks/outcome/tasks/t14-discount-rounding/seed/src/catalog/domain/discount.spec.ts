import { test } from 'node:test';
import assert from 'node:assert/strict';
import { discountAmountCents, priceAfterDiscountCents } from './discount.ts';

test('15 percent off 10.00 leaves 8.50', () => {
  assert.equal(priceAfterDiscountCents(1000, 15), 850);
});

test('15 percent off 10.00 takes 1.50', () => {
  assert.equal(discountAmountCents(1000, 15), 150);
});

test('no discount and a full discount', () => {
  assert.equal(priceAfterDiscountCents(1000, 0), 1000);
  assert.equal(priceAfterDiscountCents(1000, 100), 0);
});
