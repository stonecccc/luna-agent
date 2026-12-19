import assert from 'node:assert/strict';
import test from 'node:test';
import { Budget, canonicalIp } from '../src/budget.mjs';

test('global and IP tokens refill on monotonic time; denial does not burn other tokens', () => {
  let now = 0;
  const b = new Budget(
    {
      global: { joins: [2, 2], bytes: [2, 4], messages: [1, 2] },
      ip: { joins: [1, 1], bytes: [2, 4], messages: [1, 1] },
    },
    () => now,
  );
  const a = b.join('a').key;
  assert.equal(b.join('a').status, 429);
  const c = b.join('c').key;
  assert.ok(c);
  assert.equal(b.join('d').status, 429);
  assert.equal(b.transfer(a, c, 5), false);
  assert.equal(b.transfer(a, c, 4), true);
  assert.equal(b.transfer(c, c, 0), false); // receiver shares its own budget, no free empty messages
  now = 1000;
  assert.equal(b.transfer(a, a, 2), true); // same IP charged only once
  assert.equal(b.join('d').status, 101);
});

test('bounded IP keys survive disconnect and cannot be recycled before token refill or while active', () => {
  let now = 0;
  const b = new Budget({ maxIpKeys: 1, ipIdleMs: 100, ip: { joins: [1, 2] } }, () => now);
  const key = b.join('a').key;
  b.open(key);
  now = 3000;
  b.prune();
  assert.equal(b.join('b').status, 503);
  b.closed(key);
  assert.equal(b.join('a').status, 101);
  now = 3101;
  b.prune();
  assert.equal(b.join('b').status, 503);
  now = 4100;
  b.prune();
  assert.equal(b.join('b').status, 101);
});
test('same IPv6 and IPv4-mapped address share one canonical key; zones and proxy chains are invalid', () => {
  assert.equal(canonicalIp('2001:0db8:0000:0:0:0:0:1'), '2001:db8::1');
  assert.equal(canonicalIp('::ffff:c000:201'), '192.0.2.1');
  for (const x of [undefined, '', 'a, b', 'fe80::1%en0']) assert.equal(canonicalIp(x), null);
});
