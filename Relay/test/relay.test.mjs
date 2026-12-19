import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { on, once } from 'node:events';
import { test as nodeTest } from 'node:test';
import WebSocket from 'ws';
import { createRelay, isTrustedProxySource } from '../src/server.mjs';

const test = (name, fn) => nodeTest(name, { timeout: 8000 }, fn);
const newRoom = () => randomBytes(32).toString('hex');
const join = (c, room, role) => c.ws.send(JSON.stringify({ type: 'join', room, role }));

async function fixture(t, opts = {}) {
  const relay = createRelay(opts);
  const addr = await relay.listen(0);
  const base = `http://127.0.0.1:${addr.port}`;
  const url = `${base.replace('http:', 'ws:')}/pi-link/v1`;
  const clients = [];
  t.after(async () => {
    for (const ws of clients) ws.terminate();
    await relay.close();
  });
  async function client(options = {}) {
    const ws = new WebSocket(url, options);
    clients.push(ws);
    const messages = on(ws, 'message');
    const closed = once(ws, 'close');
    await once(ws, 'open');
    return {
      ws,
      closed,
      async control(type) {
        const {
          value: [data, binary],
        } = await messages.next();
        assert.equal(binary, false);
        assert.deepEqual(JSON.parse(data), { type });
      },
      async binary(expected) {
        const {
          value: [data, binary],
        } = await messages.next();
        assert.equal(binary, true);
        assert.deepEqual(data, expected);
      },
    };
  }
  async function member(room, role, options) {
    const c = await client(options);
    join(c, room, role);
    await c.control('ready');
    return c;
  }
  return { url, base, addr, client, member };
}

async function status(url, options) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(url, options);
    ws.once('error', reject);
    ws.once('unexpected-response', (_req, res) => {
      res.resume();
      ws.terminate();
      resolve(res.statusCode);
    });
    ws.once('open', () => {
      ws.close();
      resolve(101);
    });
  });
}
async function barrier(ws) {
  const pong = once(ws, 'pong');
  ws.ping('barrier');
  await pong;
}

test('health has only static product/protocol versions; no route or upgrade exposes rooms or PiWeb', async (t) => {
  const f = await fixture(t);
  assert.equal(f.addr.address, process.env.PI_LINK_HOST?.trim() || '127.0.0.1');
  const res = await fetch(`${f.base}/pi-link/health`);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { product: 'pi-link-relay', version: '1.0.0', protocol: 1 });
  for (const path of ['/pi-link/v1', '/pi-link/rooms', '/api/sessions', '/pi-link/health?room=x']) {
    assert.equal((await fetch(f.base + path)).status, 404);
  }
  assert.equal(await status(`${f.url}?room=x`), 404);
  assert.equal(await status(`${f.url}/`), 404);
});

test('listen defaults to 127.0.0.1 and allows explicit 0.0.0.0 binding for Docker', async (t) => {
  const relay = createRelay();
  const addr = await relay.listen(0, '0.0.0.0');
  t.after(() => relay.close());
  assert.equal(addr.address, '0.0.0.0');
  const res = await fetch(`http://127.0.0.1:${addr.port}/pi-link/health`);
  assert.equal(res.status, 200);
});

test('isTrustedProxySource canonicalizes IP and allows only loopback and RFC1918 private ranges', () => {
  const lanIp = (...octets) => octets.join('.');
  for (const trusted of [
    '127.0.0.1',
    '::1',
    '0:0:0:0:0:0:0:1',
    '::ffff:127.0.0.1',
    '10.0.0.1',
    '10.255.255.254',
    '::ffff:10.20.30.40',
    '172.16.0.1',
    '172.18.0.2',
    '172.31.255.254',
    '::ffff:172.18.0.5',
    lanIp(192, 168, 0, 1),
    lanIp(192, 168, 255, 254),
    `::ffff:${lanIp(192, 168, 1, 10)}`,
  ]) {
    assert.equal(isTrustedProxySource(trusted), true, `expected trusted: ${trusted}`);
  }
  for (const untrusted of [
    '',
    null,
    undefined,
    'not-an-ip',
    '10.0.0.1%eth0',
    '172.15.255.255',
    '172.32.0.1',
    '::ffff:172.15.0.1',
    '::ffff:172.32.0.1',
    '8.8.8.8',
    '1.1.1.1',
    '192.0.2.1',
    '192.169.0.1',
    '11.0.0.1',
    '::ffff:8.8.8.8',
    '2001:db8::1',
    '10.999.0.1',
  ]) {
    assert.equal(isTrustedProxySource(untrusted), false, `expected untrusted: ${untrusted}`);
  }
});

test('two concurrent rooms: ready/peer order, byte-exact bidirectional isolation, no replay across pairing or rejoin', async (t) => {
  const f = await fixture(t);
  const [ra, rb] = [newRoom(), newRoom()];
  const [am, bp] = await Promise.all([f.member(ra, 'mac'), f.member(rb, 'phone')]);
  am.ws.send(Buffer.from('before-pairing'));
  await barrier(am.ws);
  const [ap, bm] = await Promise.all([f.member(ra, 'phone'), f.member(rb, 'mac')]);
  await Promise.all([am, ap, bm, bp].map((c) => c.control('peer')));
  for (let n = 0; n < 12; n++) {
    const a = Buffer.concat([Buffer.from([0, 255]), randomBytes(n)]),
      b = randomBytes(18);
    const c = Buffer.from('{"type":"join"}'),
      d = Buffer.alloc(n);
    am.ws.send(a);
    bm.ws.send(b);
    ap.ws.send(c);
    bp.ws.send(d);
    await Promise.all([ap.binary(a), bp.binary(b), am.binary(c), bm.binary(d)]);
  }
  ap.ws.close();
  await am.control('left');
  am.ws.send(Buffer.from('while-away'));
  await barrier(am.ws);
  const again = await f.member(ra, 'phone');
  await again.control('peer');
  await am.control('peer');
  const fresh = randomBytes(20);
  am.ws.send(fresh);
  await again.binary(fresh);
  bm.ws.send(fresh);
  await bp.binary(fresh);
});

test('duplicate role cannot evict original; bad first frame and text after join close only offender', async (t) => {
  const f = await fixture(t);
  const room = newRoom();
  const mac = await f.member(room, 'mac');
  const phone = await f.member(room, 'phone');
  await mac.control('peer');
  await phone.control('peer');
  const impostor = await f.client();
  join(impostor, room, 'mac');
  assert.equal((await impostor.closed)[0], 1008);
  const original = randomBytes(15);
  phone.ws.send(original);
  await mac.binary(original);
  for (const invalid of ['{}', Buffer.from('binary'), ' '.repeat(513)]) {
    const c = await f.client();
    c.ws.send(invalid);
    assert.equal((await c.closed)[0], 1008);
  }
  join(phone, newRoom(), 'phone');
  assert.equal((await phone.closed)[0], 1008);
  await mac.control('left');
});

test('room cap allows counterpart of existing room and frees the slot on last leave', async (t) => {
  const f = await fixture(t, { maxRooms: 1 });
  const room = newRoom(),
    mac = await f.member(room, 'mac');
  const excess = await f.client();
  join(excess, newRoom(), 'phone');
  assert.equal((await excess.closed)[0], 1013);
  const phone = await f.member(room, 'phone');
  await phone.control('peer');
  await mac.control('peer');
  phone.ws.close();
  await mac.control('left');
  mac.ws.close();
  await mac.closed;
  await f.member(newRoom(), 'mac');
});

test('open and pre-join sockets use the same connection budget; spoofed proxy headers do not bypass it', async (t) => {
  const f = await fixture(t, { maxPerIp: 1, maxConnections: 5 });
  const c = await f.client({ headers: { 'X-Real-IP': '192.0.2.1' } });
  assert.equal(
    await status(f.url, { headers: { 'X-Real-IP': '192.0.2.2', 'X-Forwarded-For': '192.0.2.2' } }),
    429,
  );
  c.ws.close();
  await c.closed;
  await f.client();
});

test('proxy mode requires one valid overwritten IP; independent IP budgets respect total capacity', async (t) => {
  const f = await fixture(t, { proxyMode: true, maxPerIp: 1, maxConnections: 2 });
  const opt = (ip) => ({ headers: { 'X-Real-IP': ip } });
  assert.equal(await status(f.url), 400);
  assert.equal(await status(f.url, opt('192.0.2.1,192.0.2.2')), 400);
  await f.client(opt('192.0.2.1'));
  assert.equal(await status(f.url, opt('192.0.2.1')), 429);
  await f.client(opt('192.0.2.2'));
  assert.equal(await status(f.url, opt('192.0.2.3')), 503);
});

test('join and unpaired deadlines release sockets, including survivor after left', async (t) => {
  const f = await fixture(t, { joinTimeoutMs: 140, waitTimeoutMs: 250 });
  const empty = await f.client();
  assert.equal((await empty.closed)[0], 1008);
  const room = newRoom(),
    mac = await f.member(room, 'mac'),
    phone = await f.member(room, 'phone');
  await mac.control('peer');
  await phone.control('peer');
  phone.ws.close();
  await mac.control('left');
  assert.equal((await mac.closed)[0], 1008);
});

test('heartbeat removes an unresponsive peer and leaves the responsive peer usable', async (t) => {
  const f = await fixture(t, { heartbeatMs: 100 });
  const room = newRoom(),
    mac = await f.member(room, 'mac'),
    phone = await f.member(room, 'phone', { autoPong: false });
  await mac.control('peer');
  await phone.control('peer');
  assert.equal((await phone.closed)[0], 1006);
  await mac.control('left');
  const replacement = await f.member(room, 'phone');
  await replacement.control('peer');
  await mac.control('peer');
});

test('fragmented oversize binary closes the sender, never delivers a partial message', async (t) => {
  const f = await fixture(t, { maxPayload: 512 });
  const room = newRoom(),
    mac = await f.member(room, 'mac'),
    phone = await f.member(room, 'phone');
  await mac.control('peer');
  await phone.control('peer');
  mac.ws.send(Buffer.alloc(256), { fin: false });
  mac.ws.send(Buffer.alloc(257), { fin: true });
  assert.equal((await mac.closed)[0], 1009);
  await phone.control('left');
});

test('a real non-reading recipient is shed within a bounded burst; other room continues', async (t) => {
  const f = await fixture(t, {
    maxPayload: 65536,
    maxQueuedBytes: 96 * 1024,
    budgets: {
      global: { bytes: [2 ** 30, 2 ** 30], messages: [4096, 4096] },
      ip: { bytes: [2 ** 30, 2 ** 30], messages: [4096, 4096] },
    },
  });
  const slowRoom = newRoom(),
    other = newRoom();
  const mac = await f.member(slowRoom, 'mac'),
    phone = await f.member(slowRoom, 'phone');
  const mac2 = await f.member(other, 'mac'),
    phone2 = await f.member(other, 'phone');
  await Promise.all([mac, phone, mac2, phone2].map((c) => c.control('peer')));
  phone.ws.pause();
  let left = false;
  const noticed = mac.control('left').then(() => {
    left = true;
  });
  const block = Buffer.alloc(65536);
  for (let i = 0; !left && i < 1024; i++) {
    await new Promise((resolve, reject) =>
      mac.ws.send(block, (err) => (err ? reject(err) : resolve())),
    );
    await new Promise((resolve) => setImmediate(resolve));
  }
  assert.equal(left, true, 'slow recipient must be disconnected rather than queueing the burst');
  await noticed;
  const marker = randomBytes(37);
  mac2.ws.send(marker);
  await phone2.binary(marker);
  phone.ws.resume();
});

const from = (ip) => ({ headers: { 'X-Real-IP': ip } });
test('handshake rate is shared across sockets/rooms, even after disconnect; per-IP exhaustion spares other IPs', async (t) => {
  const f = await fixture(t, {
    proxyMode: true,
    budgets: { global: { joins: [1, 2] }, ip: { joins: [1, 1] } },
  });
  const a = await f.member(newRoom(), 'mac', from('192.0.2.1'));
  a.ws.close();
  await a.closed;
  assert.equal(await status(f.url, from('::ffff:192.0.2.1')), 429);
  await f.member(newRoom(), 'phone', from('192.0.2.2'));
  assert.equal(await status(f.url, from('192.0.2.3')), 429);
});

for (const scope of ['global', 'ip'])
  for (const dim of ['bytes', 'messages']) {
    test(`${scope} ${dim} transfer tokens span rooms; excess sender closes without delivering over-budget data`, async (t) => {
      const f = await fixture(t, {
        proxyMode: true,
        budgets: { [scope]: { [dim]: [1, dim === 'bytes' ? 4 : 1] } },
      });
      const [r1, r2] = [newRoom(), newRoom()];
      const a = await f.member(r1, 'mac', from('192.0.2.1')),
        ap = await f.member(r1, 'phone', from('192.0.2.2'));
      const b = await f.member(r2, 'mac', from(scope === 'ip' ? '192.0.2.1' : '192.0.2.3'));
      const bp = await f.member(r2, 'phone', from('192.0.2.4'));
      await Promise.all([a, ap, b, bp].map((c) => c.control('peer')));
      const payload = Buffer.alloc(dim === 'bytes' ? 4 : 0);
      a.ws.send(payload);
      await ap.binary(payload);
      b.ws.send(payload);
      assert.equal((await b.closed)[0], 1013);
      await bp.control('left');
    });
  }

test('IP table at capacity rejects a fresh IP until the old socket leaves and its idle key expires', async (t) => {
  const f = await fixture(t, {
    proxyMode: true,
    budgets: { maxIpKeys: 1, ipIdleMs: 150, ip: { joins: [100, 8] } },
  });
  const a = await f.client(from('192.0.2.1'));
  assert.equal(await status(f.url, from('192.0.2.2')), 503);
  a.ws.close();
  await a.closed;
  assert.equal(await status(f.url, from('192.0.2.2')), 503);
  await new Promise((resolve) => setTimeout(resolve, 400));
  await f.client(from('192.0.2.2'));
});

test('unpaired binary and WebSocket pings also consume shared message tokens', async (t) => {
  const f = await fixture(t, { budgets: { ip: { messages: [1, 1] } } });
  const mac = await f.member(newRoom(), 'mac');
  await barrier(mac.ws);
  mac.ws.send(Buffer.alloc(0));
  assert.equal((await mac.closed)[0], 1013);
});
