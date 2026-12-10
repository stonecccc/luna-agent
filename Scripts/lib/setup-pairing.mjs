import { spawnSync } from 'node:child_process';
import crypto from 'node:crypto';
import http from 'node:http';
import os from 'node:os';
import readline from 'node:readline';
import { buildMicroPageHTML, PAIRING_TTL_MS } from '../luna-setup-html.mjs';
import { appendLog, DEFAULT_PORT, fetchJson, normalizeEndpointURL } from './setup-network.mjs';

function resolveExpirySeconds(expiresAt) {
  if (typeof expiresAt === 'number') {
    return expiresAt > 1e12 ? Math.floor(expiresAt / 1000) : Math.floor(expiresAt);
  }
  return (
    Math.floor(Date.parse(expiresAt || '') / 1000) ||
    Math.floor((Date.now() + PAIRING_TTL_MS) / 1000)
  );
}

export function buildLunaPairV3Payload({
  pairCode,
  expiresAt,
  envId = '',
  host = '',
  endpoints = [],
  e2ee = null,
  extra = null,
}) {
  if (!pairCode || typeof pairCode !== 'string') {
    throw new Error('缺少一次性配对凭证');
  }
  const safeEndpoints = (endpoints || [])
    .map((ep) => {
      const url = normalizeEndpointURL(ep.url, ep.kind);
      return url ? { kind: ep.kind || 'lan', url, p: Number(ep.p) || 10 } : null;
    })
    .filter(Boolean);

  if (safeEndpoints.length === 0) {
    throw new Error('未找到手机可达的网络地址（已拒绝回环地址）');
  }

  const payload = {
    v: 3,
    type: 'luna-direct-pair',
    pairCode,
    exp: resolveExpirySeconds(expiresAt),
    host: (host || os.hostname() || 'My Mac').replace(/\.local$/i, ''),
    endpoints: safeEndpoints,
  };
  if (envId) payload.envId = String(envId);
  if (e2ee?.pub) payload.e2ee = e2ee;
  if (extra && typeof extra === 'object') payload.extra = extra;
  return payload;
}

export function encodeLunaPairV3URI(payload) {
  const json = JSON.stringify(payload);
  const b64url = Buffer.from(json, 'utf8').toString('base64url');
  return `luna-agent://pair?v=3&d=${b64url}`;
}

export function decodeLunaPairV3URI(uri) {
  const parsed = new URL(uri);
  if (parsed.protocol !== 'luna-agent:' || parsed.hostname !== 'pair') {
    throw new Error('不是有效的 luna-agent 配对链接');
  }
  const ver = parsed.searchParams.get('v');
  const encoded = parsed.searchParams.get('d');
  if (ver !== '3' || !encoded) {
    throw new Error('不支持的配对协议版本或缺少数据');
  }
  const raw = Buffer.from(encoded, 'base64url').toString('utf8');
  return JSON.parse(raw);
}

export function formatSafetyCode(rawCode, pairCode) {
  if (rawCode && typeof rawCode === 'string' && rawCode.trim()) {
    return rawCode.trim().toUpperCase();
  }
  const digest = crypto
    .createHash('sha256')
    .update(String(pairCode || ''))
    .digest('hex')
    .toUpperCase();
  return `${digest.slice(0, 4)}-${digest.slice(4, 8)}`;
}

export async function probeLocalEngine(port = DEFAULT_PORT, fetchImpl = fetchJson) {
  const base = `http://127.0.0.1:${port}`;
  const health = await fetchImpl(`${base}/api/health`, {}, 2000);
  if (health.ok) {
    const env = await fetchImpl(`${base}/.well-known/openmausbot/environment`, {}, 2000);
    return {
      running: true,
      base,
      environmentId: env.body?.environmentId || env.body?.id || '',
      serverName: env.body?.label || env.body?.computerName || '',
    };
  }
  const bots = await fetchImpl(`${base}/api/bots?messages=0`, {}, 2000);
  if (bots.ok) {
    return { running: true, base, environmentId: '', serverName: '' };
  }
  return { running: false, base, environmentId: '', serverName: '' };
}

export async function mintPairingCode(port = DEFAULT_PORT, options = {}, fetchImpl = fetchJson) {
  const base = `http://127.0.0.1:${port}`;
  const res = await fetchImpl(
    `${base}/api/auth/pairing`,
    {
      method: 'POST',
      body: JSON.stringify({
        label: options.label || 'Luna Agent',
        scopes: ['admin', 'client'],
        ttlMs: options.ttlMs || PAIRING_TTL_MS,
      }),
    },
    5000,
  );

  if (!res.ok || !res.body?.credential) {
    const detail = res.body?.error || res.error || `状态异常 (${res.status})`;
    appendLog(`mintPairingCode failed: ${detail}`);
    throw new Error('暂时无法生成配对码，请确认电脑端助手引擎正在运行。');
  }
  return {
    id: res.body.id || '',
    code: res.body.code || '',
    credential: res.body.credential,
    expiresAt: res.body.expiresAt || new Date(Date.now() + PAIRING_TTL_MS).toISOString(),
    serverName: res.body.serverName || '',
    publicUrl: res.body.url ? new URL(res.body.url).origin : res.body.publicUrl || null,
  };
}

export async function listSessions(port = DEFAULT_PORT, fetchImpl = fetchJson) {
  const res = await fetchImpl(`http://127.0.0.1:${port}/api/auth/sessions`, {}, 3000);
  if (!res.ok || !Array.isArray(res.body?.sessions)) return [];
  return res.body.sessions;
}

export async function listOpenPairings(port = DEFAULT_PORT, fetchImpl = fetchJson) {
  const res = await fetchImpl(`http://127.0.0.1:${port}/api/auth/pairing`, {}, 3000);
  if (!res.ok) return { pairings: [], publicUrl: null };
  return {
    pairings: Array.isArray(res.body?.pairings) ? res.body.pairings : [],
    publicUrl: res.body?.publicUrl || null,
  };
}

export function isAllowedMicroPageHost(hostHeader, port) {
  if (!hostHeader || !port) return false;
  const normalized = String(hostHeader).trim().toLowerCase();
  return normalized === `127.0.0.1:${port}` || normalized === `localhost:${port}`;
}

export function isAllowedMicroPageOrigin(originHeader, port) {
  if (originHeader === undefined || originHeader === '') return true;
  if (!port) return false;
  const normalized = String(originHeader).trim().toLowerCase();
  return normalized === `http://127.0.0.1:${port}` || normalized === `http://localhost:${port}`;
}

function writeForbidden(res) {
  res.writeHead(403, {
    'Content-Type': 'text/plain; charset=utf-8',
    'Cache-Control': 'no-store',
  });
  res.end('Forbidden');
}

function writeMicroJson(res, status, payload) {
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
  });
  res.end(JSON.stringify(payload));
}

function isRequestAllowed(req, boundPort) {
  if (!isAllowedMicroPageHost(req.headers.host, boundPort)) return false;
  if (req.method === 'POST' || req.headers.origin !== undefined) {
    return isAllowedMicroPageOrigin(req.headers.origin, boundPort);
  }
  return true;
}

async function handleMicroPageRoute(
  req,
  res,
  pathname,
  { getState, getPairedStatus, onRefresh, modelNotice },
) {
  if (req.method === 'GET' && pathname === '/') {
    const state = getState();
    res.writeHead(200, {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
    });
    res.end(
      buildMicroPageHTML({
        hostName: state.hostName,
        safetyCode: state.safetyCode,
        initialSvg: state.svg,
        expiresAtMs: state.expiresAtMs,
        channelSummary: state.channelSummary,
        modelNotice,
      }),
    );
    return;
  }
  if (req.method === 'GET' && pathname === '/api/status') {
    const status = getPairedStatus();
    writeMicroJson(res, 200, {
      paired: Boolean(status.paired),
      deviceLabel: status.deviceLabel || '',
    });
    return;
  }
  if (req.method === 'POST' && pathname === '/api/refresh') {
    try {
      const fresh = await onRefresh();
      writeMicroJson(res, 200, {
        svg: fresh.svg,
        safetyCode: fresh.safetyCode,
        expiresAtMs: fresh.expiresAtMs,
      });
    } catch (err) {
      res.writeHead(500, { 'Content-Type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify({ error: err.message }));
    }
    return;
  }
  res.writeHead(404);
  res.end('Not found');
}

export function createPairingMicroServer({
  getState,
  getPairedStatus,
  onRefresh,
  modelNotice = null,
}) {
  const server = http.createServer(async (req, res) => {
    const addr = server.address();
    const boundPort = typeof addr === 'object' && addr ? addr.port : null;
    if (!isRequestAllowed(req, boundPort)) {
      writeForbidden(res);
      return;
    }
    const reqUrl = new URL(req.url || '/', `http://127.0.0.1:${boundPort || 80}`);
    await handleMicroPageRoute(req, res, reqUrl.pathname, {
      getState,
      getPairedStatus,
      onRefresh,
      modelNotice,
    });
  });
  return server;
}

export async function checkModelsReady(port = DEFAULT_PORT, fetchImpl = fetchJson) {
  const inst = await fetchImpl(`http://127.0.0.1:${port}/api/instances`, {}, 2500);
  if (!inst.ok) return { ready: false, count: 0 };
  const rawList = Array.isArray(inst.body) ? inst.body : inst.body?.instances || [];
  const usable = rawList.filter((item) => item && item.disabled !== true && item.unusable !== true);
  return { ready: usable.length > 0, count: usable.length };
}

function askQuestionTTY(promptText) {
  return new Promise((resolve) => {
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
    rl.question(promptText, (answer) => {
      rl.close();
      resolve(String(answer || '').trim());
    });
  });
}

function defaultRunSetup(binary) {
  if (!binary) return false;
  const res = spawnSync(binary, ['setup'], { stdio: 'inherit' });
  return res.status === 0;
}

export async function guideFirstModelSetup({
  port = DEFAULT_PORT,
  bin = null,
  interactive = false,
  askFn = askQuestionTTY,
  runSetupFn = null,
} = {}) {
  if (!interactive) {
    console.log('');
    console.log('  !  提示：电脑端还没有登录 AI 账号（先继续为你生成手机二维码）。');
    console.log('     手机扫码连上后，在设置里登录 1 个 AI 账号或粘贴 API Key 就能开始聊天。');
    return { action: 'skipped-non-tty' };
  }

  console.log('');
  console.log('  还差 1 小步：给 Luna Agent 连上 1 个 AI 账号（连上后就能发消息）');
  console.log('  ──────────────────────────────────────────');
  console.log('    1. 登录已有 AI 账号（推荐，按提示几秒完成）');
  console.log('    2. 粘贴 1 个 API Key（支持主流 AI 平台）');
  console.log('    3. 先跳过，稍后在手机或电脑设置里再配');
  console.log('');

  const choice = await askFn('  请输入数字（直接回车默认选 3 先跳过）：');
  if (choice === '1' || choice === '2') {
    const runner = runSetupFn || defaultRunSetup;
    const mode = choice === '1' ? 'login' : 'apikey';
    const promptMsg =
      choice === '2'
        ? '\n  接下来会打开本机安全配置向导，按提示粘贴你的 API Key 即可（不会保存到任何日志）。\n'
        : '\n  正在为你打开 AI 账号登录向导…\n';
    console.log(promptMsg);
    const ok = runner(bin, { mode, port });
    if (ok) {
      console.log('  ✓  AI 账号配置完成，继续为你弹出手机二维码！');
      return { action: mode, configured: true };
    }
    console.log('  !  暂未完成 AI 账号配置，先继续为你弹出二维码；连上后可随时在设置里补配。');
    return { action: mode, configured: false };
  }

  console.log(
    '  !  已跳过 AI 账号配置：手机扫码连上后，在设置里登录 1 个 AI 账号或填入 Key 就能开始聊天。',
  );
  return { action: 'skip', configured: false };
}
