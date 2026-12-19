import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { once } from 'node:events';
import { createServer } from 'node:net';
import test from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import WebSocket from 'ws';

test('standalone process needs no credentials and logs no requests, join, body or close reason', {
  timeout: 8000,
}, async (t) => {
  const probe = createServer().listen(0, '127.0.0.1');
  await once(probe, 'listening');
  const { port } = probe.address();
  await new Promise((resolve) => probe.close(resolve));
  const child = spawn(
    process.execPath,
    [fileURLToPath(new URL('../src/main.mjs', import.meta.url))],
    {
      env: { PI_LINK_PORT: String(port) },
      stdio: ['ignore', 'pipe', 'pipe'],
    },
  );
  const output = [];
  child.stdout.on('data', (b) => output.push(b));
  child.stderr.on('data', (b) => output.push(b));
  const exit = once(child, 'close');
  t.after(async () => {
    child.kill('SIGKILL');
    await exit;
  });
  const base = `http://127.0.0.1:${port}`;
  let res;
  for (let i = 0; i < 100 && !res; i++) {
    try {
      res = await fetch(`${base}/pi-link/health`);
    } catch {
      await delay(20);
    }
  }
  assert.equal(res?.status, 200);
  assert.equal((await fetch(`${base}/pi-link/health?trace=privacy-canary`)).status, 404);
  const ws = new WebSocket(`ws://127.0.0.1:${port}/pi-link/v1`);
  await once(ws, 'open');
  const ready = once(ws, 'message');
  ws.send(JSON.stringify({ type: 'join', room: randomBytes(32).toString('hex'), role: 'mac' }));
  assert.deepEqual(JSON.parse((await ready)[0]), { type: 'ready' });
  ws.send(Buffer.from('body-canary'));
  const closed = once(ws, 'close');
  ws.close(1000, 'reason-canary');
  await closed;
  child.kill('SIGTERM');
  assert.deepEqual(await exit, [0, null]);
  assert.equal(Buffer.concat(output).length, 0);
});
