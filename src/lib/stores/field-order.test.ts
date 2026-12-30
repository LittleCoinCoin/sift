import { test } from 'node:test';
import assert from 'node:assert/strict';
import { orderFields } from './field-order.ts';

test('fields follow the settings order, not the alphabet or the incoming order', () => {
  const fields = { amount: '5', entity: 'ACME', date: '2026-01-01' };
  assert.deepEqual(orderFields(fields, ['date', 'entity', 'amount']), [
    ['date', '2026-01-01'],
    ['entity', 'ACME'],
    ['amount', '5'],
  ]);
});

test('fields missing from the settings come last, alphabetically', () => {
  const fields = { vendor: 'v', address: 'a', total: 't', date: 'd' };
  assert.deepEqual(
    orderFields(fields, ['total', 'not_extracted_yet', 'date']).map(([key]) => key),
    ['total', 'date', 'address', 'vendor'],
  );
});
