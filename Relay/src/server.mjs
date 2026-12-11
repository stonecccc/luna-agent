import { once } from 'node:events';
import http from 'node:http';
import WebSocket, { WebSocketServer } from 'ws';
import pkg from '../package.json' with { type: 'json' };
import { Budget, canonicalIp } from './budget.mjs';
import { createConfigApi } from './config-api.mjs';
import { createMeshRelay } from './mesh-relay.mjs';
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
const JSON_CLOSE_HEADERS = Object.freeze({
  'Content-Type': 'application/json',
  'Cache-Control': 'no-store',
  Connection: 'close',
});
const opposite = (role) => (role === 'mac' ? 'phone' : 'mac');

export function isTrustedProxySource(source) {
  const ip = canonicalIp(source);
  if (!ip) return false;
  if (ip === '127.0.0.1' || ip === '::1') return true;
  const parts = ip.split('.');
  if (parts.length !== 4) return false;
  const [a, b] = parts.map(Number);
  return a === 10 || (a === 192 && b === 168) || (a === 172 && b >= 16 && b <= 31);
}

function validateOverrides(overrides) {
  for (const [k, v] of Object.entries(overrides)) {
    if (!Object.hasOwn(defaults, k) || !Number.isSafeInteger(v) || v < 1 || v > 2 ** 31 - 1) {
      throw new Error('invalid relay limit');
    }
  }
}

async function tryHandleConfig(handleConfig, req, res) {
  if (!handleConfig) return false;
  try {
    return Boolean(await handleConfig(req, res));
  } catch {
    if (!res.headersSent) {
      res.writeHead(500, JSON_CLOSE_HEADERS);
      res.end('{"ok":false,"error":"internal error"}');
    }
    return true;
  }
}

function createHttpRequestHandler(handleConfig, meshRelay) {
  return async (req, res) => {
    if (meshRelay.handleHttp(req, res)) return;
    if (await tryHandleConfig(handleConfig, req, res)) return;
    const ok = req.method === 'GET' && req.url === '/pi-link/health';
    res.writeHead(ok ? 200 : 404, JSON_CLOSE_HEADERS);
    res.end(ok ? health : '{}');
  };
}

function rejectUpgrade(socket, code) {
  socket.once('error', () => socket.destroy());
  socket.end(
    `HTTP/1.1 ${code} ${http.STATUS_CODES[code]}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`,
    () => socket.destroy(),
  );
}

function resolveUpgradeIp(req, socket, proxyMode) {
  const source = socket.remoteAddress;
  if (!proxyMode) return canonicalIp(source);
  // Only local loopback or private-network reverse proxies (e.g. Docker Caddy/Nginx) may set X-Real-IP.
  const forwarded = canonicalIp(req.headers['x-real-ip']);
  return isTrustedProxySource(source) && forwarded ? forwarded : null;
}

function handleJoinFrame(s, data, binary, ctx) {
  const m = parseJoin(data, binary);
  if (!m) return s.ws.close(1008);
  let slots = ctx.rooms.get(m.room);
  if (!slots) {
    if (ctx.rooms.size >= ctx.cfg.maxRooms) return s.ws.close(1013);
    slots = { mac: null, phone: null };
    ctx.rooms.set(m.room, slots);
  }
  if (slots[m.role]) return s.ws.close(1008);
  slots[m.role] = s;
  s.room = m.room;
  s.role = m.role;
  clearTimeout(s.timer);
  if (!ctx.tell(s, 'ready')) return;
  const peer = slots[opposite(s.role)];
  if (peer && peer.ws.readyState === WebSocket.OPEN) {
    clearTimeout(peer.timer);
    if (ctx.tell(peer, 'peer')) ctx.tell(s, 'peer');
  } else {
    ctx.deadline(s, ctx.cfg.waitTimeoutMs);
  }
}

function handleRelayBinaryFrame(s, data, binary, ctx) {
  if (!binary) return s.ws.close(1008);
  const peer = ctx.rooms.get(s.room)[opposite(s.role)];
  if (!ctx.budget.transfer(s.key, peer?.key, data.length)) return s.ws.close(1013);
  if (peer) sendBounded(peer.ws, data, true, ctx.cfg.maxQueuedBytes);
}

function handleSocketClose(s, ctx) {
  clearTimeout(s.timer);
  ctx.sockets.delete(s);
  ctx.budget.closed(s.key);
  if (s.room === null) return;
  const slots = ctx.rooms.get(s.room);
  slots[s.role] = null;
  const peer = slots[opposite(s.role)];
  if (!peer) ctx.rooms.delete(s.room);
  else if (ctx.tell(peer, 'left')) ctx.deadline(peer, ctx.cfg.waitTimeoutMs);
}

function attachSocketHandlers(ws, key, ctx) {
  const s = { ws, key, alive: true, room: null, role: null, timer: null };
  ctx.sockets.add(s);
  ctx.budget.open(key);
  ctx.deadline(s, ctx.cfg.joinTimeoutMs);

  ws.on('error', () => {
    /* ws handles its close; do not log input or peer identifiers. */
  });
  ws.on('ping', (data) => {
    if (ws.readyState !== WebSocket.OPEN) return;
    if (!ctx.budget.transfer(key, null, data.length)) return ws.close(1013);
    if (ws.bufferedAmount + data.length + 10 > ctx.cfg.maxQueuedBytes) return ws.terminate();
    ws.pong(data);
  });
  ws.on('pong', (data) => {
    if (
      ws.readyState === WebSocket.OPEN &&
      !receivePong(s, data.length, (n) => ctx.budget.transfer(key, null, n))
    ) {
      ws.close(1013);
    }
  });
  ws.on('message', (data, binary) => {
    if (ws.readyState !== WebSocket.OPEN) return;
    if (s.room === null) handleJoinFrame(s, data, binary, ctx);
    else handleRelayBinaryFrame(s, data, binary, ctx);
  });
  ws.once('close', () => handleSocketClose(s, ctx));
}

function sweepHeartbeats(sockets, maxQueuedBytes) {
  for (const s of sockets) {
    if (s.ws.readyState !== WebSocket.OPEN) continue;
    if (!s.alive || s.ws.bufferedAmount + 10 > maxQueuedBytes) {
      s.ws.terminate();
    } else {
      s.alive = false;
      s.ws.ping();
    }
  }
}

export function createRelay({
  proxyMode = false,
  budgets = {},
  configApi = null,
  ...overrides
} = {}) {
  validateOverrides(overrides);
  const cfg = { ...defaults, ...overrides };
  const rooms = new Map();
  const sockets = new Set();
  const budget = new Budget(budgets);
  const handleConfig = configApi ? createConfigApi(configApi) : null;
  const meshRelay = createMeshRelay();

  const server = http.createServer(
    {
      maxHeaderSize: 8192,
      headersTimeout: 5000,
      requestTimeout: 0,
      connectionsCheckingInterval: 1000,
      keepAliveTimeout: 5000,
    },
    createHttpRequestHandler(handleConfig, meshRelay),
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

  const ctx = {
    cfg,
    rooms,
    sockets,
    budget,
    tell: (s, event) => sendBounded(s.ws, control[event], false, cfg.maxQueuedBytes),
    deadline(s, ms) {
      clearTimeout(s.timer);
      s.timer = setTimeout(() => {
        if (s.ws.readyState === WebSocket.OPEN) s.ws.close(1008);
      }, ms);
    },
  };

  server.on('upgrade', (req, socket, head) => {
    if (meshRelay.handleUpgrade(req, socket, head)) return;
    if (req.method !== 'GET' || req.url !== '/pi-link/v1') return rejectUpgrade(socket, 404);
    const ip = resolveUpgradeIp(req, socket, proxyMode);
    if (proxyMode && !ip) return rejectUpgrade(socket, 400);
    const admission = budget.join(ip);
    if (admission.status !== 101) return rejectUpgrade(socket, admission.status);
    if (sockets.size >= cfg.maxConnections) return rejectUpgrade(socket, 503);
    if (admission.key.active >= cfg.maxPerIp) return rejectUpgrade(socket, 429);
    wss.handleUpgrade(req, socket, head, (ws) => attachSocketHandlers(ws, admission.key, ctx));
  });

  const pulse = setInterval(() => sweepHeartbeats(sockets, cfg.maxQueuedBytes), cfg.heartbeatMs);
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
      meshRelay.close();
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
