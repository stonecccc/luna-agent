import assert from 'node:assert/strict';
import { once } from 'node:events';
import http from 'node:http';
import test from 'node:test';
import { createMeshTunnelAgent } from '../src/mesh-relay.mjs';
import { createRelay } from '../src/server.mjs';

async function startMockNodeGateway(label) {
  const aborted = [];
  const server = http.createServer((req, res) => {
    if (req.url === '/api/luna/ping') {
      const body = JSON.stringify({ ok: true, label, auth: req.headers.authorization || '' });
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(body);
      return;
    }
    if (req.url === '/api/echo' && req.method === 'POST') {
      const chunks = [];
      req.on('data', (c) => chunks.push(c));
      req.on('end', () => {
        const body = JSON.stringify({
          label,
          received: Buffer.concat(chunks).toString('utf8'),
          auth: req.headers.authorization || '',
        });
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(body);
      });
      return;
    }
    if (req.url === '/api/stream') {
      res.writeHead(200, {
        'Content-Type': 'text/event-stream',
        'Cache-Control': 'no-cache',
      });
      res.write(`data: {"label":"${label}","seq":1}\n\n`);
      const t = setTimeout(() => {
        if (!res.writableEnded) res.write(`data: {"label":"${label}","seq":2}\n\n`);
      }, 60);
      req.on('close', () => {
        clearTimeout(t);
        aborted.push(label);
      });
      return;
    }
    res.writeHead(404, { 'Content-Type': 'application/json' });
    res.end('{"error":"not_found"}');
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  return {
    port: server.address().port,
    aborted,
    async close() {
      server.closeAllConnections();
      await new Promise((r) => server.close(r));
    },
  };
}

function waitConnected(agentOpts) {
  return new Promise((resolve) => {
    const agent = createMeshTunnelAgent({
      ...agentOpts,
      onStateChange(state) {
        if (state === 'connected') resolve(agent);
      },
    });
  });
}

test('Luna Mesh Relay: 单域名多节点 HTTP/SSE 转发、跨节点隔离与防抢注', async () => {
  const relay = createRelay();
  const { port: relayPort } = await relay.listen(0);
  const nodeA = await startMockNodeGateway('home-server');
  const nodeB = await startMockNodeGateway('bj-server');

  const secretA = 'secret-home-node-aaaaaaaaaaaaaaaa';
  const secretB = 'secret-bj-node-bbbbbbbbbbbbbbbbbb';
  const wsURL = `ws://127.0.0.1:${relayPort}/luna-mesh/tunnel`;
  const httpBase = `http://127.0.0.1:${relayPort}`;

  const agentA = await waitConnected({
    relayWSURL: wsURL,
    nodeId: 'luna-home-node',
    tunnelSecret: secretA,
    targetBaseURL: `http://127.0.0.1:${nodeA.port}`,
  });
  const agentB = await waitConnected({
    relayWSURL: wsURL,
    nodeId: 'luna-bj-node',
    tunnelSecret: secretB,
    targetBaseURL: `http://127.0.0.1:${nodeB.port}`,
  });

  try {
    // 1. Health check
    const healthRes = await fetch(`${httpBase}/luna-mesh/health`);
    assert.equal(healthRes.status, 200);
    const health = await healthRes.json();
    assert.equal(health.ok, true);
    assert.equal(health.product, 'luna-mesh-relay');

    // 2. GET & Authorization passthrough on both nodes via single domain
    const pingA = await fetch(`${httpBase}/n/luna-home-node/api/luna/ping`, {
      headers: { Authorization: 'Bearer tok-home' },
    });
    assert.equal(pingA.status, 200);
    assert.deepEqual(await pingA.json(), {
      ok: true,
      label: 'home-server',
      auth: 'Bearer tok-home',
    });

    const postB = await fetch(`${httpBase}/n/luna-bj-node/api/echo`, {
      method: 'POST',
      headers: { Authorization: 'Bearer tok-bj', 'Content-Type': 'text/plain' },
      body: 'hello-bj',
    });
    assert.equal(postB.status, 200);
    assert.deepEqual(await postB.json(), {
      label: 'bj-server',
      received: 'hello-bj',
      auth: 'Bearer tok-bj',
    });

    // 3. SSE streaming + client disconnect propagation
    const ac = new AbortController();
    const sseRes = await fetch(`${httpBase}/n/luna-home-node/api/stream`, { signal: ac.signal });
    assert.equal(sseRes.status, 200);
    const reader = sseRes.body.getReader();
    const first = await reader.read();
    assert.match(Buffer.from(first.value).toString('utf8'), /"seq":1/);
    ac.abort();
    await new Promise((r) => setTimeout(r, 80));
    assert.ok(nodeA.aborted.includes('home-server'));

    // 4. Hijack protection: wrong secret cannot kick out nodeA
    const evilCloseCode = await new Promise((resolve) => {
      const evil = createMeshTunnelAgent({
        relayWSURL: wsURL,
        nodeId: 'luna-home-node',
        tunnelSecret: 'wrong-secret-zzzzzzzzzzzzzzzzzzzz',
        targetBaseURL: `http://127.0.0.1:${nodeB.port}`,
        reconnectMinMs: 60000,
        onStateChange(state, detail) {
          if (state === 'reconnecting') {
            evil.stop();
            resolve(detail);
          }
        },
      });
    });
    assert.match(evilCloseCode, /1008/);
    const stillA = await fetch(`${httpBase}/n/luna-home-node/api/luna/ping`);
    assert.equal((await stillA.json()).label, 'home-server');

    // 5. Isolation: nodeA goes offline -> 503 for A, nodeB continues unaffected
    agentA.stop();
    await new Promise((r) => setTimeout(r, 80));
    const offlineA = await fetch(`${httpBase}/n/luna-home-node/api/luna/ping`);
    assert.equal(offlineA.status, 503);
    const aliveB = await fetch(`${httpBase}/n/luna-bj-node/api/luna/ping`);
    assert.equal(aliveB.status, 200);
    assert.equal((await aliveB.json()).label, 'bj-server');
  } finally {
    agentA.stop();
    agentB.stop();
    await nodeA.close();
    await nodeB.close();
    await relay.close();
  }
});
