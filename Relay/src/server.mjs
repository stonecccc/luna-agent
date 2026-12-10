import { once } from 'node:events';
import http from 'node:http';
import WebSocket, { WebSocketServer } from 'ws';
import pkg from '../package.json' with { type: 'json' };
import { Budget, canonicalIp } from './budget.mjs';
import { createConfigApi } from './config-api.mjs';
import { parseJoin, receivePong, sendBounded } from './protocol.mjs';

const defaults = Object.freeze({
  maxConnections: 64,
  maxRooms: 32,
  maxPerIp: 8,
  joinTimeoutMs: 5000,
  waitTimeoutMs: 120000,
  heartbeatMs: 30000,
  maxPayload: 512 * 1024,
  maxQueuedBytes: 1024 * 1024,
});
const health = JSON.stringify({ product: pkg.name, version: pkg.version, protocol: 1 });
const control = Object.freeze({
  ready: '{"type":"ready"}',
  peer: '{"type":"peer"}',
  left: '{"type":"left"}',
});
const opposite = (role) => (role === 'mac' ? 'phone' : 'mac');

export function isTrustedProxySource(source) {
  const ip = canonicalIp(source);
  if (!ip) return false;
  if (ip === '127.0.0.1' || ip === '::1') return true;
  const parts = ip.split('.');
  if (parts.length === 4) {
    const [a, b] = parts.map(Number);
    if (a === 10) return true;
    if (a === 192 && b === 168) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
  }
  return false;
}

export function createRelay({
  proxyMode = false,
  budgets = {},
  configApi = null,
  ...overrides
} = {}) {
  for (const [k, v] of Object.entries(overrides)) {
    if (!Object.hasOwn(defaults, k) || !Number.isSafeInteger(v) || v < 1 || v > 2 ** 31 - 1)
      throw new Error('invalid relay limit');
  }
  const cfg = { ...defaults, ...overrides };
  const rooms = new Map(),
    sockets = new Set();
  const budget = new Budget(budgets);
  const handleConfig = configApi ? createConfigApi(configApi) : null;
  const server = http.createServer(
    {
      maxHeaderSize: 8192,
      headersTimeout: 5000,
      requestTimeout: 10000,
      connectionsCheckingInterval: 1000,
      keepAliveTimeout: 2000,
    },
    async (req, res) => {
      if (handleConfig) {
        try {
          if (await handleConfig(req, res)) return;
        } catch {
          if (!res.headersSent) {
            res.writeHead(500, {
              'Content-Type': 'application/json',
              'Cache-Control': 'no-store',
              Connection: 'close',
            });
            res.end('{"ok":false,"error":"internal error"}');
          }
          return;
        }
      }
      const ok = req.method === 'GET' && req.url === '/pi-link/health';
      res.writeHead(ok ? 200 : 404, {
        'Content-Type': 'application/json',
        'Cache-Control': 'no-store',
        Connection: 'close',
      });
      res.end(ok ? health : '{}');
    },
  );
  server.maxConnections = cfg.maxConnections + 64; // also bound partial HTTP requests
  server.on('clientError', (_err, socket) => socket.destroy());
  const wss = new WebSocketServer({
    noServer: true,
    clientTracking: false,
    perMessageDeflate: false,
    maxPayload: cfg.maxPayload,
    maxFragments: 128,
    maxBufferedChunks: 1024,
    autoPong: false,
    closeTimeout: 1500,
    allowSynchronousEvents: false,
    handleProtocols: () => false,
  });
  const tell = (s, event) => sendBounded(s.ws, control[event], false, cfg.maxQueuedBytes);
  function deadline(s, ms) {
    clearTimeout(s.timer);
    s.timer = setTimeout(() => {
      if (s.ws.readyState === WebSocket.OPEN) s.ws.close(1008);
    }, ms);
  }
  function accept(ws, key) {
    const s = { ws, key, alive: true, room: null, role: null, timer: null };
    sockets.add(s);
    budget.open(key);
    deadline(s, cfg.joinTimeoutMs);
    ws.on('error', () => {
      /* ws handles its close; do not log input or peer identifiers. */
    });
    ws.on('ping', (data) => {
      if (ws.readyState !== WebSocket.OPEN) return;
      if (!budget.transfer(key, null, data.length)) return ws.close(1013);
      if (ws.bufferedAmount + data.length + 10 > cfg.maxQueuedBytes) return ws.terminate();
      ws.pong(data);
    });
    ws.on('pong', (data) => {
      if (
        ws.readyState === WebSocket.OPEN &&
        !receivePong(s, data.length, (n) => budget.transfer(key, null, n))
      )
        ws.close(1013);
    });
    ws.on('message', (data, binary) => {
      if (ws.readyState !== WebSocket.OPEN) return;
      if (s.room === null) {
        const m = parseJoin(data, binary);
        if (!m) return ws.close(1008);
        let slots = rooms.get(m.room);
        if (!slots) {
          if (rooms.size >= cfg.maxRooms) return ws.close(1013);
          slots = { mac: null, phone: null };
          rooms.set(m.room, slots);
        }
        if (slots[m.role]) return ws.close(1008);
        slots[m.role] = s;
        s.room = m.room;
        s.role = m.role;
        clearTimeout(s.timer);
        if (!tell(s, 'ready')) return;
        const peer = slots[opposite(s.role)];
        if (peer && peer.ws.readyState === WebSocket.OPEN) {
          clearTimeout(peer.timer);
          if (tell(peer, 'peer')) tell(s, 'peer');
        } else {
          deadline(s, cfg.waitTimeoutMs);
        }
        return;
      }
      if (!binary) return ws.close(1008);
      const peer = rooms.get(s.room)[opposite(s.role)];
      if (!budget.transfer(key, peer?.key, data.length)) return ws.close(1013);
      if (peer) sendBounded(peer.ws, data, true, cfg.maxQueuedBytes);
    });
    ws.once('close', () => {
      clearTimeout(s.timer);
      sockets.delete(s);
      budget.closed(key);
      if (s.room === null) return;
      const slots = rooms.get(s.room);
      slots[s.role] = null;
      const peer = slots[opposite(s.role)];
      if (!peer) rooms.delete(s.room);
      else if (tell(peer, 'left')) deadline(peer, cfg.waitTimeoutMs);
    });
  }

  server.on('upgrade', (req, socket, head) => {
    function reject(code) {
      socket.once('error', () => socket.destroy());
      socket.end(
        `HTTP/1.1 ${code} ${http.STATUS_CODES[code]}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`,
        () => socket.destroy(),
      );
    }
    if (req.method !== 'GET' || req.url !== '/pi-link/v1') return reject(404);
    const source = socket.remoteAddress;
    let ip = canonicalIp(source);
    if (proxyMode) {
      // Only local loopback or private-network reverse proxies (e.g. Docker Caddy/Nginx) may set X-Real-IP.
      ip = canonicalIp(req.headers['x-real-ip']);
      if (!isTrustedProxySource(source) || !ip) return reject(400);
    }
    const admission = budget.join(ip);
    if (admission.status !== 101) return reject(admission.status);
    if (sockets.size >= cfg.maxConnections) return reject(503);
    if (admission.key.active >= cfg.maxPerIp) return reject(429);
    wss.handleUpgrade(req, socket, head, (ws) => accept(ws, admission.key));
  });
  const pulse = setInterval(() => {
    for (const s of sockets) {
      if (s.ws.readyState !== WebSocket.OPEN) continue;
      if (!s.alive || s.ws.bufferedAmount + 10 > cfg.maxQueuedBytes) s.ws.terminate();
      else {
        s.alive = false;
        s.ws.ping();
      }
    }
  }, cfg.heartbeatMs);
  pulse.unref();
  const reap = setInterval(() => budget.prune(), budget.interval);
  reap.unref();
  return {
    async listen(port = 18106, host = process.env.PI_LINK_HOST?.trim() || '127.0.0.1') {
      server.listen(port, host);
      await once(server, 'listening');
      return server.address();
    },
    async close() {
      clearInterval(pulse);
      clearInterval(reap);
      const stopped = new Promise((resolve, reject) =>
        server.close((err) => (err ? reject(err) : resolve())),
      );
      for (const s of sockets) s.ws.terminate();
      server.closeAllConnections();
      wss.close();
      await stopped;
    },
  };
}
