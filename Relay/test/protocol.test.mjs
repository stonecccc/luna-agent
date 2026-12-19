import assert from 'node:assert/strict';
import test from 'node:test';
import { parseJoin, sendBounded } from '../src/protocol.mjs';

const room = 'a0'.repeat(32);
const join = { type: 'join', room, role: 'mac' };
const bytes = (x) => Buffer.from(JSON.stringify(x));

test('join accepts only a small text envelope, a lower-case 256-bit room and an exact role', () => {
  for (const role of ['mac', 'phone']) {
    assert.deepEqual(parseJoin(bytes({ ...join, role }), false), { room, role });
  }
  for (const [data, binary] of [
    [bytes(join), true],
    [Buffer.from('{'), false],
    [bytes(null), false],
    [bytes([]), false],
    ...[
      {},
      { ...join, type: 'hello' },
      { ...join, extra: true },
      { ...join, role: 'Phone' },
      ...[room.toUpperCase(), room.slice(1), `${room}0`, `${room}\n`, null, [room]].map((room) => ({
        ...join,
        room,
      })),
    ].map((x) => [bytes(x), false]),
    [Buffer.concat([Buffer.alloc(512, 32), bytes(join)]), false],
  ])
    assert.equal(parseJoin(data, binary), null);
});

test('slow recipient: include next frame and overhead, terminate instead of queueing or retrying', () => {
  const sent = [],
    ws = {
      readyState: 1,
      bufferedAmount: 80,
      dead: false,
      send(data, opts) {
        sent.push([data, opts.binary]);
      },
      terminate() {
        this.dead = true;
      },
    };
  const opaque = Buffer.from([255, 0, 127]);
  assert.equal(sendBounded(ws, opaque, true, 100), true);
  assert.deepEqual(sent, [[opaque, true]]);
  assert.equal(sendBounded(ws, Buffer.alloc(20), true, 100), false);
  assert.equal(ws.dead, true);
  assert.equal(sent.length, 1);
  ws.readyState = 3;
  assert.equal(sendBounded(ws, opaque, true, 100), false);
});

import { receivePong } from '../src/protocol.mjs';

test('expected empty heartbeat reply is free once; other control traffic shares the frame budget', () => {
  let count = 0;
  const client = { alive: false },
    charge = (bytes) => {
      count += 1;
      return bytes === 0;
    };
  assert.equal(receivePong(client, 0, charge), true);
  assert.equal(client.alive, true);
  assert.equal(count, 0);
  assert.equal(receivePong(client, 0, charge), true);
  assert.equal(receivePong(client, 1, charge), false);
  assert.equal(count, 2);
});
