import http from 'node:http';
import https from 'node:https';
import WebSocket from 'ws';

export const NODE_ID_RE = /^[A-Za-z0-9_-]{8,64}$/;

const HOP_BY_HOP_HEADERS = new Set([
  'connection',
  'keep-alive',
  'proxy-authenticate',
  'proxy-authorization',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
  'host',
  'x-forwarded-for',
  'x-forwarded-host',
  'x-forwarded-proto',
  'x-real-ip',
  'cf-connecting-ip',
  'cf-ipcountry',
  'cf-ray',
  'cf-visitor',
]);

export function sanitizeHeaders(rawHeaders) {
  const out = {};
  if (!rawHeaders || typeof rawHeaders !== 'object') return out;
  for (const [k, v] of Object.entries(rawHeaders)) {
    const lower = k.toLowerCase();
    if (HOP_BY_HOP_HEADERS.has(lower)) continue;
    if (v === undefined) continue;
    out[lower] = Array.isArray(v) ? v.join(', ') : String(v);
  }
  return out;
}

export function sendFrame(ws, obj, maxQueuedBytes = 4 * 1024 * 1024) {
  if (!ws || ws.readyState !== WebSocket.OPEN) return false;
  if (ws.bufferedAmount > maxQueuedBytes) return false;
  try {
    ws.send(JSON.stringify(obj), { binary: false, compress: false });
    return true;
  } catch {
    return false;
  }
}

function safeDestroy(stream) {
  if (!stream) return;
  try {
    stream.destroy();
  } catch (err) {
    void err;
  }
}

/**
 * 宿主节点侧出站隧道客户端（运行在 Mac mini / 家庭服务器 / 测试服务器 / 任何用户的电脑上）
 * 主动连往单一通用中继 wss://<relay>/luna-mesh/tunnel，把收到的请求转发到本机伴生网关。
 */
export function createMeshTunnelAgent({
  relayWSURL,
  nodeId,
  tunnelSecret,
  targetBaseURL,
  reconnectMinMs = 1500,
  reconnectMaxMs = 30000,
  heartbeatMs = 20000,
  onStateChange = null,
}) {
  if (!relayWSURL || !NODE_ID_RE.test(String(nodeId || '')) || !tunnelSecret || !targetBaseURL) {
    throw new Error(
      'createMeshTunnelAgent: missing required relayWSURL/nodeId/tunnelSecret/targetBaseURL',
    );
  }
  const targetOrigin = new URL(targetBaseURL);
  const httpMod = targetOrigin.protocol === 'https:' ? https : http;

  let stopped = false;
  let ws = null;
  let reconnectTimer = null;
  let pingTimer = null;
  let backoffMs = reconnectMinMs;
  /** @type {Map<string, { req: http.ClientRequest, res?: http.IncomingMessage }>} */
  const activeReqs = new Map();

  function emitState(state, detail = '') {
    try {
      onStateChange?.(state, detail);
    } catch (err) {
      void err;
    }
  }

  function abortAllUpstream() {
    for (const [, item] of activeReqs) {
      safeDestroy(item.req);
      safeDestroy(item.res);
    }
    activeReqs.clear();
  }

  function scheduleReconnect(reason) {
    if (stopped) return;
    emitState('reconnecting', reason);
    clearTimeout(reconnectTimer);
    const delay = backoffMs;
    backoffMs = Math.min(reconnectMaxMs, Math.round(backoffMs * 1.8));
    reconnectTimer = setTimeout(connect, delay);
    reconnectTimer.unref?.();
  }

  function handleRelayFrame(msg) {
    if (!msg || typeof msg !== 'object') return;
    if (msg.type === 'registered') {
      backoffMs = reconnectMinMs;
      emitState('connected', msg.nodeId);
      return;
    }
    if (msg.type === 'pong') return;

    const rid = typeof msg.rid === 'string' ? msg.rid : '';
    if (!rid) return;

    if (msg.type === 'req_start') {
      const headers = sanitizeHeaders(msg.headers);
      headers.host = targetOrigin.host;
      const upstreamReq = httpMod.request(
        {
          protocol: targetOrigin.protocol,
          hostname: targetOrigin.hostname,
          port: targetOrigin.port || (targetOrigin.protocol === 'https:' ? 443 : 80),
          method: typeof msg.method === 'string' ? msg.method : 'GET',
          path: typeof msg.path === 'string' && msg.path.startsWith('/') ? msg.path : '/',
          headers,
          rejectUnauthorized: false,
        },
        (upstreamRes) => {
          const item = activeReqs.get(rid);
          if (!item) {
            upstreamRes.destroy();
            return;
          }
          item.res = upstreamRes;
          sendFrame(ws, {
            type: 'res_head',
            rid,
            status: upstreamRes.statusCode || 502,
            headers: sanitizeHeaders(upstreamRes.headers),
          });
          upstreamRes.on('data', (chunk) => {
            const MAX_SLICE = 128 * 1024;
            for (let offset = 0; offset < chunk.length; offset += MAX_SLICE) {
              const slice = chunk.subarray(offset, Math.min(offset + MAX_SLICE, chunk.length));
              sendFrame(ws, { type: 'res_chunk', rid, b64: slice.toString('base64') });
            }
          });
          upstreamRes.on('end', () => {
            activeReqs.delete(rid);
            sendFrame(ws, { type: 'res_end', rid });
          });
          upstreamRes.on('error', (err) => {
            activeReqs.delete(rid);
            sendFrame(ws, { type: 'res_error', rid, error: err.message });
          });
        },
      );

      upstreamReq.on('error', (err) => {
        activeReqs.delete(rid);
        sendFrame(ws, { type: 'res_error', rid, error: err.message });
      });

      activeReqs.set(rid, { req: upstreamReq });
      return;
    }

    const item = activeReqs.get(rid);
    if (!item) return;

    if (msg.type === 'req_body') {
      if (typeof msg.b64 === 'string' && msg.b64.length > 0) {
        item.req.write(Buffer.from(msg.b64, 'base64'));
      }
    } else if (msg.type === 'req_end') {
      item.req.end();
    } else if (msg.type === 'req_abort') {
      activeReqs.delete(rid);
      safeDestroy(item.req);
      safeDestroy(item.res);
    }
  }

  function connect() {
    if (stopped) return;
    emitState('connecting', relayWSURL);
    const sock = new WebSocket(relayWSURL, { perMessageDeflate: false });
    ws = sock;

    sock.on('open', () => {
      sendFrame(sock, { type: 'register', nodeId, tunnelSecret });
      clearInterval(pingTimer);
      pingTimer = setInterval(() => {
        if (sock.readyState === WebSocket.OPEN) {
          sendFrame(sock, { type: 'ping' });
        }
      }, heartbeatMs);
      pingTimer.unref?.();
    });

    sock.on('message', (raw, isBinary) => {
      if (isBinary) return;
      try {
        handleRelayFrame(JSON.parse(raw.toString('utf8')));
      } catch (err) {
        void err;
      }
    });

    sock.on('error', () => {
      // handled on close
    });

    sock.once('close', (code, reasonBuf) => {
      clearInterval(pingTimer);
      abortAllUpstream();
      if (ws === sock) ws = null;
      scheduleReconnect(`closed:${code}:${reasonBuf?.toString?.() || ''}`);
    });
  }

  connect();

  return {
    stop() {
      stopped = true;
      clearTimeout(reconnectTimer);
      clearInterval(pingTimer);
      abortAllUpstream();
      try {
        ws?.close(1000, 'agent_stop');
      } catch (err) {
        void err;
      }
      ws = null;
    },
  };
}
