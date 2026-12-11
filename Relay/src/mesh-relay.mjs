import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import WebSocket, { WebSocketServer } from 'ws';
import { NODE_ID_RE, sanitizeHeaders, sendFrame } from './mesh-relay-agent.mjs';

export { createMeshTunnelAgent } from './mesh-relay-agent.mjs';

const NODE_ROUTE_RE = /^\/n\/([A-Za-z0-9_-]{8,64})(\/.*)?$/;
const HEALTH_BODY = JSON.stringify({ ok: true, product: 'luna-mesh-relay', protocol: 1 });

function hashSecret(secret) {
  return createHash('sha256').update(String(secret)).digest();
}

function safeHashEqual(a, b) {
  if (!Buffer.isBuffer(a) || !Buffer.isBuffer(b) || a.length !== b.length) return false;
  return timingSafeEqual(a, b);
}

function writeJson(res, status, obj) {
  if (res.writableEnded || res.destroyed) return;
  const body = JSON.stringify(obj);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
    'Cache-Control': 'no-store',
  });
  res.end(body);
}

/**
 * 通用单域名多节点反向 HTTP/SSE 中继：
 * - 宿主节点主动出站连 wss://<relay>/luna-mesh/tunnel 注册 { type:"register", nodeId, tunnelSecret }
 * - 客户端统一访问 https://<relay>/n/<nodeId>/<path...>（单域名承载无限多用户多节点）
 */
export function createMeshRelay(options = {}) {
  const maxNodes = options.maxNodes ?? 256;
  const maxPinnedSecrets = options.maxPinnedSecrets ?? 1024;
  const maxInFlightPerNode = options.maxInFlightPerNode ?? 64;
  const maxReqBodyBytes = options.maxReqBodyBytes ?? 16 * 1024 * 1024;
  const maxPayload = options.maxPayload ?? 1024 * 1024;
  const registerTimeoutMs = options.registerTimeoutMs ?? 8000;
  const heartbeatMs = options.heartbeatMs ?? 25000;
  const requestHeadTimeoutMs = options.requestHeadTimeoutMs ?? 30000;

  /** @type {Map<string, { nodeId: string, secretHash: Buffer, ws: WebSocket, alive: boolean, inFlight: Map<string, any> }>} */
  const nodes = new Map();
  /** @type {Map<string, Buffer>} nodeId -> pinned secret hash (survives brief reconnects to prevent hijacking) */
  const pinnedSecrets = new Map();
  /** @type {Set<WebSocket>} */
  const pendingSockets = new Set();

  const wss = new WebSocketServer({
    noServer: true,
    clientTracking: false,
    perMessageDeflate: false,
    maxPayload,
    autoPong: true,
  });

  function cleanupNode(entry, ws) {
    if (nodes.get(entry.nodeId) === entry && entry.ws === ws) {
      nodes.delete(entry.nodeId);
    }
    for (const [, inflight] of entry.inFlight) {
      clearTimeout(inflight.headTimer);
      if (!inflight.res.headersSent) {
        writeJson(inflight.res, 502, { ok: false, error: 'node_disconnected' });
      } else if (!inflight.res.writableEnded) {
        inflight.res.end();
      }
    }
    entry.inFlight.clear();
  }

  function acceptTunnel(ws) {
    pendingSockets.add(ws);
    let registeredEntry = null;

    const regTimer = setTimeout(() => {
      if (!registeredEntry && ws.readyState === WebSocket.OPEN) {
        ws.close(1008, 'register_timeout');
      }
    }, registerTimeoutMs);
    regTimer.unref?.();

    ws.on('pong', () => {
      if (registeredEntry) registeredEntry.alive = true;
    });

    ws.on('error', () => {
      // handled by close
    });

    ws.on('message', (raw, isBinary) => {
      if (isBinary) {
        ws.close(1008, 'text_frames_only');
        return;
      }
      let msg;
      try {
        msg = JSON.parse(raw.toString('utf8'));
      } catch {
        ws.close(1008, 'invalid_json');
        return;
      }
      if (!msg || typeof msg !== 'object') {
        ws.close(1008, 'invalid_frame');
        return;
      }

      if (!registeredEntry) {
        if (msg.type !== 'register') {
          ws.close(1008, 'expected_register');
          return;
        }
        const nodeId = typeof msg.nodeId === 'string' ? msg.nodeId.trim() : '';
        const secret = typeof msg.tunnelSecret === 'string' ? msg.tunnelSecret.trim() : '';
        if (!NODE_ID_RE.test(nodeId) || secret.length < 24 || secret.length > 256) {
          ws.close(1008, 'invalid_credentials');
          return;
        }
        const secretHash = hashSecret(secret);
        const existingPin = pinnedSecrets.get(nodeId);
        if (existingPin && !safeHashEqual(existingPin, secretHash)) {
          ws.close(1008, 'node_secret_mismatch');
          return;
        }
        const existingNode = nodes.get(nodeId);
        if (!existingNode && nodes.size >= maxNodes) {
          ws.close(1013, 'relay_full');
          return;
        }

        clearTimeout(regTimer);
        pendingSockets.delete(ws);
        if (!pinnedSecrets.has(nodeId) && pinnedSecrets.size >= maxPinnedSecrets) {
          for (const key of pinnedSecrets.keys()) {
            if (!nodes.has(key)) {
              pinnedSecrets.delete(key);
              if (pinnedSecrets.size < maxPinnedSecrets) break;
            }
          }
        }
        pinnedSecrets.delete(nodeId);
        pinnedSecrets.set(nodeId, secretHash);

        const entry = {
          nodeId,
          secretHash,
          ws,
          alive: true,
          inFlight: new Map(),
        };
        registeredEntry = entry;
        nodes.set(nodeId, entry);

        if (existingNode && existingNode.ws !== ws) {
          try {
            existingNode.ws.close(1000, 'replaced_by_reconnect');
          } catch (err) {
            void err;
          }
          cleanupNode(existingNode, existingNode.ws);
        }

        sendFrame(ws, { type: 'registered', nodeId, protocol: 1 });
        return;
      }

      const rid = typeof msg.rid === 'string' ? msg.rid : '';
      if (msg.type === 'ping') {
        registeredEntry.alive = true;
        sendFrame(ws, { type: 'pong', ts: Date.now() });
        return;
      }
      if (!rid) return;
      const inflight = registeredEntry.inFlight.get(rid);
      if (!inflight) return;

      if (msg.type === 'res_head') {
        clearTimeout(inflight.headTimer);
        if (!inflight.res.headersSent) {
          const status =
            Number.isInteger(msg.status) && msg.status >= 100 && msg.status <= 599
              ? msg.status
              : 502;
          const headers = sanitizeHeaders(msg.headers);
          const ct = String(headers['content-type'] || '').toLowerCase();
          if (ct.includes('text/event-stream')) {
            headers['x-accel-buffering'] = 'no';
            headers['cache-control'] = 'no-cache, no-transform';
          }
          inflight.res.writeHead(status, headers);
          inflight.res.flushHeaders?.();
        }
      } else if (msg.type === 'res_chunk') {
        if (
          typeof msg.b64 === 'string' &&
          msg.b64.length > 0 &&
          !inflight.res.writableEnded &&
          !inflight.res.destroyed
        ) {
          const buf = Buffer.from(msg.b64, 'base64');
          inflight.res.write(buf);
        }
      } else if (msg.type === 'res_end') {
        clearTimeout(inflight.headTimer);
        registeredEntry.inFlight.delete(rid);
        if (!inflight.res.headersSent) {
          inflight.res.writeHead(204);
        }
        if (!inflight.res.writableEnded) {
          inflight.res.end();
        }
      } else if (msg.type === 'res_error') {
        clearTimeout(inflight.headTimer);
        registeredEntry.inFlight.delete(rid);
        if (!inflight.res.headersSent) {
          writeJson(inflight.res, 502, { ok: false, error: msg.error || 'node_upstream_error' });
        } else if (!inflight.res.writableEnded) {
          inflight.res.end();
        }
      }
    });

    ws.once('close', () => {
      clearTimeout(regTimer);
      pendingSockets.delete(ws);
      if (registeredEntry) {
        cleanupNode(registeredEntry, ws);
      }
    });
  }

  function handleUpgrade(req, socket, head) {
    const pathname = (req.url || '').split('?')[0];
    if (req.method !== 'GET' || pathname !== '/luna-mesh/tunnel') {
      return false;
    }
    wss.handleUpgrade(req, socket, head, (ws) => acceptTunnel(ws));
    return true;
  }

  function handleHttp(req, res) {
    const rawUrl = req.url || '/';
    const qIdx = rawUrl.indexOf('?');
    const pathname = qIdx >= 0 ? rawUrl.slice(0, qIdx) : rawUrl;
    const search = qIdx >= 0 ? rawUrl.slice(qIdx) : '';

    if (req.method === 'GET' && pathname === '/luna-mesh/health') {
      res.writeHead(200, {
        'Content-Type': 'application/json; charset=utf-8',
        'Content-Length': Buffer.byteLength(HEALTH_BODY),
        'Cache-Control': 'no-store',
      });
      res.end(HEALTH_BODY);
      return true;
    }

    const match = pathname.match(NODE_ROUTE_RE);
    if (!match) return false;

    const nodeId = match[1];
    const forwardPath = (match[2] || '/') + search;
    const entry = nodes.get(nodeId);
    if (!entry || entry.ws.readyState !== WebSocket.OPEN) {
      writeJson(res, 503, { ok: false, error: 'node_offline', nodeId });
      return true;
    }
    if (entry.inFlight.size >= maxInFlightPerNode) {
      writeJson(res, 429, { ok: false, error: 'node_busy', nodeId });
      return true;
    }

    const rid = randomBytes(12).toString('hex');
    const headTimer = setTimeout(() => {
      if (!entry.inFlight.has(rid)) return;
      entry.inFlight.delete(rid);
      sendFrame(entry.ws, { type: 'req_abort', rid });
      if (!res.headersSent) {
        writeJson(res, 504, { ok: false, error: 'node_gateway_timeout' });
      } else if (!res.writableEnded) {
        res.end();
      }
    }, requestHeadTimeoutMs);
    headTimer.unref?.();

    entry.inFlight.set(rid, { res, headTimer });

    const reqHeaders = sanitizeHeaders(req.headers);
    if (
      !sendFrame(entry.ws, {
        type: 'req_start',
        rid,
        method: req.method || 'GET',
        path: forwardPath,
        headers: reqHeaders,
      })
    ) {
      clearTimeout(headTimer);
      entry.inFlight.delete(rid);
      writeJson(res, 503, { ok: false, error: 'node_tunnel_congested' });
      return true;
    }

    let reqBytes = 0;
    let reqAborted = false;

    req.on('data', (chunk) => {
      if (reqAborted) return;
      reqBytes += chunk.length;
      if (reqBytes > maxReqBodyBytes) {
        reqAborted = true;
        clearTimeout(headTimer);
        entry.inFlight.delete(rid);
        sendFrame(entry.ws, { type: 'req_abort', rid });
        writeJson(res, 413, { ok: false, error: 'payload_too_large' });
        req.destroy();
        return;
      }
      const MAX_SLICE = 128 * 1024;
      for (let offset = 0; offset < chunk.length; offset += MAX_SLICE) {
        const slice = chunk.subarray(offset, Math.min(offset + MAX_SLICE, chunk.length));
        if (!sendFrame(entry.ws, { type: 'req_body', rid, b64: slice.toString('base64') })) {
          reqAborted = true;
          clearTimeout(headTimer);
          entry.inFlight.delete(rid);
          writeJson(res, 503, { ok: false, error: 'node_tunnel_congested' });
          req.destroy();
          return;
        }
      }
    });

    req.on('end', () => {
      if (reqAborted) return;
      sendFrame(entry.ws, { type: 'req_end', rid });
    });

    res.on('close', () => {
      if (entry.inFlight.has(rid)) {
        clearTimeout(headTimer);
        entry.inFlight.delete(rid);
        sendFrame(entry.ws, { type: 'req_abort', rid });
      }
    });

    return true;
  }

  const pulse = setInterval(() => {
    for (const entry of nodes.values()) {
      if (entry.ws.readyState !== WebSocket.OPEN) continue;
      if (entry.alive) {
        entry.alive = false;
        try {
          entry.ws.ping();
        } catch {
          entry.ws.terminate();
        }
      } else {
        entry.ws.terminate();
      }
    }
  }, heartbeatMs);
  pulse.unref?.();

  return {
    handleHttp,
    handleUpgrade,
    activeNodeCount: () => nodes.size,
    hasNode: (nodeId) => nodes.has(nodeId),
    close() {
      clearInterval(pulse);
      for (const ws of pendingSockets) ws.terminate();
      pendingSockets.clear();
      for (const entry of nodes.values()) {
        entry.ws.terminate();
        cleanupNode(entry, entry.ws);
      }
      nodes.clear();
      wss.close();
    },
  };
}
