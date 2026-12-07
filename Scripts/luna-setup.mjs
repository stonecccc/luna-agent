#!/usr/bin/env node
/**
 * Luna Agent 电脑端一键安装、扫码直连（luna-pair-v3）与一键体检 CLI
 *
 * 子命令：
 *   setup   （默认）检测或接管本机助手引擎 → 自动配通手机可达通道 → 置顶弹出高清二维码
 *   pair    立即签发 5 分钟一次性安全配对码并弹出二维码窗（附终端二维码兜底）
 *   doctor  一键 7 项体检（加 --fix 自动安全自愈，绝不拉起已主动停用的服务）
 *   status  查看本机助手运行状态与手机可达通道
 *   devices 查看已连接手机列表（加 --revoke <id> 独立吊销单台设备）
 *
 * 安全红线：
 * - 严禁把 127.0.0.1 / localhost / ::1 写入配对二维码
 * - 严禁把长期主 Token 写入二维码，仅使用原生 /api/auth/pairing 签发的 5 分钟一次性凭证
 * - 零明文 PNG 落盘，微页仅监听 127.0.0.1 随机端口并在配对完成后自动销毁
 * - 先探测既有实例，绝不覆盖或重启老用户现有配置
 */

import http from 'node:http';
import os from 'node:os';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';
import { renderQRSvg, renderQRTerminal } from './luna-qr-terminal.mjs';

const DEFAULT_PORT = 8799;
const PAIRING_TTL_MS = 300_000; // 5 分钟一次即焚
const MICRO_PAGE_MAX_LIFETIME_MS = 15 * 60 * 1000; // 15 分钟兜底自动销毁
const LOG_FILE = path.join(os.tmpdir(), 'luna-setup.log');

// MARK: - 安全日志（绝不记录凭证与 Token 明文）

export function redactSecrets(text) {
  return String(text || '')
    .replace(/omb_pair_[A-Za-z0-9_-]+/g, 'omb_pair_[REDACTED]')
    .replace(/Bearer\s+[A-Za-z0-9._-]+/gi, 'Bearer [REDACTED]')
    .replace(/"(credential|token|mausBotToken|pairCode|apiKey)"\s*:\s*"[^"]*"/gi, '"$1":"[REDACTED]"');
}

function appendLog(line) {
  try {
    const entry = `[${new Date().toISOString()}] ${redactSecrets(line)}\n`;
    fs.appendFileSync(LOG_FILE, entry, { mode: 0o600 });
  } catch {
    // 忽略临时目录写入失败
  }
}

// MARK: - 地址校验与端点采集（严禁回环入码）

export function isLoopbackOrInvalidHost(rawHost) {
  if (!rawHost || typeof rawHost !== 'string') return true;
  const host = rawHost.trim().toLowerCase().replace(/^\[|\]$/g, '');
  if (!host) return true;
  if (host === 'localhost' || host === '::1' || host === '0.0.0.0' || host === '::') return true;
  if (host.endsWith('.localhost')) return true;
  if (/^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(host)) return true;
  if (/^169\.254\.\d{1,3}\.\d{1,3}$/.test(host)) return true;
  if (/^fe80:/i.test(host)) return true;
  return false;
}

export function isPrivateIPv4(ip) {
  if (typeof ip !== 'string') return false;
  const parts = ip.split('.').map(Number);
  if (parts.length !== 4 || parts.some((n) => !Number.isInteger(n) || n < 0 || n > 255)) return false;
  const [a, b] = parts;
  if (a === 10) return true;
  if (a === 172 && b >= 16 && b <= 31) return true;
  if (a === 192 && b === 168) return true;
  return false;
}

export function normalizeEndpointURL(rawUrl, kind) {
  if (!rawUrl || typeof rawUrl !== 'string') return null;
  let parsed;
  try {
    parsed = new URL(rawUrl.trim());
  } catch {
    return null;
  }
  if (!['http:', 'https:'].includes(parsed.protocol)) return null;
  if (isLoopbackOrInvalidHost(parsed.hostname)) return null;

  const isLocalKind = kind === 'lan' || kind === 'bonjour';
  if (!isLocalKind && parsed.protocol !== 'https:') {
    // 非局域网通道（tailnet / tunnel / public）强制 HTTPS
    return null;
  }
  if (isLocalKind && parsed.protocol === 'http:') {
    const h = parsed.hostname.toLowerCase();
    if (!isPrivateIPv4(h) && !h.endsWith('.local')) {
      return null;
    }
  }
  return parsed.origin;
}

export function detectTailscaleDNSName(execFn = execFileSync) {
  try {
    const out = execFn('tailscale', ['status', '--json'], {
      timeout: 2000,
      stdio: ['ignore', 'pipe', 'ignore'],
      encoding: 'utf8',
    });
    const parsed = JSON.parse(out);
    if (parsed?.BackendState !== 'Running') return null;
    const rawDns = String(parsed?.Self?.DNSName || '').replace(/\.$/, '').trim();
    if (!rawDns || !rawDns.includes('.')) return null;
    return rawDns;
  } catch {
    return null;
  }
}

export function collectReachableEndpoints({
  port = DEFAULT_PORT,
  networkInterfaces = os.networkInterfaces(),
  hostname = os.hostname(),
  tailscaleDnsName = null,
  publicUrl = null,
  extraEndpoints = [],
} = {}) {
  const candidates = [];
  const seen = new Set();

  const pushCandidate = (kind, rawUrl, p) => {
    const normalized = normalizeEndpointURL(rawUrl, kind);
    if (!normalized || seen.has(normalized)) return;
    seen.add(normalized);
    candidates.push({ kind, url: normalized, p });
  };

  // 1. 局域网 IPv4（优先 en0 / en1 Wi-Fi）
  const ifaceEntries = Object.entries(networkInterfaces || {}).sort(([a], [b]) => {
    const score = (name) => (name === 'en0' ? 0 : name === 'en1' ? 1 : name.startsWith('en') ? 2 : 5);
    return score(a) - score(b);
  });

  let lanPriority = 10;
  for (const [, addrs] of ifaceEntries) {
    for (const addr of addrs || []) {
      const fam = addr.family === 'IPv4' || addr.family === 4;
      if (!fam || addr.internal) continue;
      if (!isPrivateIPv4(addr.address)) continue;
      pushCandidate('lan', `http://${addr.address}:${port}`, lanPriority);
      lanPriority += 1;
    }
  }

  // 2. Bonjour / mDNS (.local)
  const cleanHost = String(hostname || '')
    .trim()
    .replace(/\.local$/i, '')
    .replace(/[^A-Za-z0-9-]/g, '-');
  if (cleanHost && !isLoopbackOrInvalidHost(cleanHost)) {
    pushCandidate('bonjour', `http://${cleanHost}.local:${port}`, 20);
  }

  // 3. Tailscale HTTPS
  if (tailscaleDnsName) {
    const dns = String(tailscaleDnsName).replace(/\.$/, '').replace(/^https?:\/\//i, '');
    pushCandidate('tailnet', `https://${dns}`, 30);
  }

  // 4. 官方隧道 / 公网 HTTPS（来自上游 pairing.publicUrl 或显式参数）
  if (publicUrl) {
    pushCandidate('tunnel', publicUrl, 40);
  }

  // 5. 额外自定义通道
  for (const item of extraEndpoints) {
    if (item && typeof item === 'object' && item.url) {
      pushCandidate(item.kind || 'public', item.url, Number(item.p) || 50);
    }
  }

  return candidates.sort((a, b) => a.p - b.p);
}

// MARK: - luna-pair-v3 紧凑协议编解码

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

  const expSeconds =
    typeof expiresAt === 'number'
      ? (expiresAt > 1e12 ? Math.floor(expiresAt / 1000) : Math.floor(expiresAt))
      : Math.floor(Date.parse(expiresAt || '') / 1000) || Math.floor((Date.now() + PAIRING_TTL_MS) / 1000);

  const payload = {
    v: 3,
    type: 'luna-direct-pair',
    pairCode,
    exp: expSeconds,
    host: (host || os.hostname() || 'My Mac').replace(/\.local$/i, ''),
    endpoints: safeEndpoints,
  };
  if (envId) payload.envId = String(envId);
  if (e2ee && e2ee.pub) payload.e2ee = e2ee;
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
  const digest = crypto.createHash('sha256').update(String(pairCode || '')).digest('hex').toUpperCase();
  return `${digest.slice(0, 4)}-${digest.slice(4, 8)}`;
}

// MARK: - 上游 OpenMausBot 本机回环接口调用

async function fetchJson(url, options = {}, timeoutMs = 4000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(url, {
      ...options,
      signal: controller.signal,
      headers: {
        Accept: 'application/json',
        ...(options.body ? { 'Content-Type': 'application/json' } : {}),
        ...(options.headers || {}),
      },
    });
    const text = await res.text();
    let body = null;
    try {
      body = text ? JSON.parse(text) : null;
    } catch {
      body = { raw: text };
    }
    return { ok: res.ok, status: res.status, body };
  } catch (err) {
    return { ok: false, status: 0, error: err?.message || String(err), body: null };
  } finally {
    clearTimeout(timer);
  }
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
    5000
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
    publicUrl: res.body.url ? new URL(res.body.url).origin : (res.body.publicUrl || null),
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

// MARK: - 检测本机 launchd 状态（严禁覆盖老用户配置，严禁拉起已停用服务）

export function inspectLaunchAgents(homeDir = os.homedir()) {
  const dir = path.join(homeDir, 'Library', 'LaunchAgents');
  const found = [];
  if (!fs.existsSync(dir)) return found;
  for (const name of fs.readdirSync(dir)) {
    if (!/openmausbot|mausbot|luna/i.test(name) || !name.endsWith('.plist')) continue;
    const full = path.join(dir, name);
    let disabled = false;
    try {
      const content = fs.readFileSync(full, 'utf8');
      if (/<key>Disabled<\/key>\s*<true\s*\/>/i.test(content)) disabled = true;
    } catch {
      // ignore
    }
    found.push({ name, path: full, disabled });
  }
  return found;
}

export function findOpenMausBotBinary() {
  const isolatedBin = path.join(os.homedir(), '.local', 'share', 'luna-agent', 'runtime', 'node_modules', '.bin', 'openmausbot');
  if (fs.existsSync(isolatedBin)) return isolatedBin;
  const userBin = path.join(os.homedir(), '.local', 'bin', 'openmausbot');
  if (fs.existsSync(userBin)) return userBin;
  try {
    const resolved = execFileSync('which', ['openmausbot'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
    if (resolved) return resolved;
  } catch {
    // not in PATH
  }
  return null;
}

// MARK: - 内存态高清二维码临时微页（Apple Pro Titanium 暗色规范，零落盘）

export function buildMicroPageHTML({ hostName, safetyCode, initialSvg, expiresAtMs, channelSummary, modelNotice = '' }) {
  const safeHost = String(hostName || '这台电脑').replace(/[<>&"]/g, '');
  const safeCode = String(safetyCode || '').replace(/[<>&"]/g, '');
  const safeSummary = String(channelSummary || '同 Wi-Fi 毫秒级直连').replace(/[<>&"]/g, '');
  const safeNotice = String(modelNotice || '').replace(/[<>&"]/g, '');
  return `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Luna Agent · 手机扫码直连</title>
<style>
  :root {
    color-scheme: dark;
    --bg: #0B0B0C;
    --card: #161617;
    --border: rgba(255,255,255,0.09);
    --text: #F5F5F7;
    --muted: #86868B;
    --blue: #2997FF;
    --green: #30D158;
    --amber: #FF9F0A;
  }
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body {
    min-height: 100vh;
    background: radial-gradient(circle at 50% 0%, #1A1D24 0%, var(--bg) 62%);
    color: var(--text);
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 24px;
    -webkit-font-smoothing: antialiased;
  }
  .card {
    width: 100%;
    max-width: 420px;
    background: var(--card);
    border: 1px solid var(--border);
    border-radius: 28px;
    padding: 32px 28px 26px;
    text-align: center;
    box-shadow: 0 24px 64px rgba(0,0,0,0.55);
  }
  .badge {
    display: inline-flex;
    align-items: center;
    gap: 8px;
    padding: 6px 14px;
    border-radius: 999px;
    background: rgba(41,151,255,0.12);
    color: var(--blue);
    font-size: 13px;
    font-weight: 600;
    margin-bottom: 16px;
  }
  h1 {
    font-size: 24px;
    font-weight: 600;
    letter-spacing: -0.02em;
    margin-bottom: 8px;
  }
  .subtitle {
    font-size: 14px;
    color: var(--muted);
    line-height: 1.5;
    margin-bottom: 24px;
  }
  .qr-shell {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    padding: 16px;
    border-radius: 22px;
    background: #FFFFFF;
    box-shadow: 0 12px 32px rgba(0,0,0,0.35);
    transition: transform 0.34s cubic-bezier(0.22, 1, 0.36, 1), opacity 0.28s ease;
  }
  .qr-shell svg { display: block; width: 248px; height: 248px; }
  .status-row {
    margin-top: 20px;
    display: inline-flex;
    align-items: center;
    gap: 8px;
    font-size: 14px;
    font-weight: 500;
    color: var(--text);
  }
  .dot {
    width: 9px;
    height: 9px;
    border-radius: 50%;
    background: var(--green);
    box-shadow: 0 0 10px var(--green);
    animation: pulse 1.8s ease-in-out infinite;
  }
  @keyframes pulse {
    0%, 100% { opacity: 1; transform: scale(1); }
    50% { opacity: 0.45; transform: scale(0.82); }
  }
  .progress-wrap {
    margin: 14px auto 0;
    width: 248px;
    height: 4px;
    border-radius: 999px;
    background: rgba(255,255,255,0.08);
    overflow: hidden;
  }
  .progress-bar {
    height: 100%;
    width: 100%;
    background: var(--blue);
    transition: width 0.8s linear;
  }
  .meta {
    margin-top: 14px;
    font-size: 13px;
    color: var(--muted);
    line-height: 1.6;
  }
  .meta strong { color: var(--text); font-weight: 600; }
  .actions {
    margin-top: 20px;
    display: flex;
    justify-content: center;
    gap: 10px;
  }
  button {
    appearance: none;
    border: 0;
    border-radius: 12px;
    padding: 10px 18px;
    font-size: 14px;
    font-weight: 500;
    cursor: pointer;
    background: #2C2C2E;
    color: var(--text);
    transition: background 0.18s ease, transform 0.12s ease;
  }
  button:hover { background: #3A3A3C; }
  button:active { transform: scale(0.97); }
  .success-panel {
    display: none;
    padding: 28px 12px 12px;
  }
  .check-circle {
    width: 72px;
    height: 72px;
    margin: 0 auto 18px;
    border-radius: 50%;
    background: rgba(48,209,88,0.16);
    color: var(--green);
    display: flex;
    align-items: center;
    justify-content: center;
    font-size: 36px;
    font-weight: 700;
  }
  .paired .qr-section { display: none; }
  .paired .success-panel { display: block; }
</style>
</head>
<body>
  <main class="card" id="card">
    <div class="badge">Luna Agent · ${safeHost}</div>
    <section class="qr-section">
      <h1>手机扫一扫，3 秒直连</h1>
      <p class="subtitle">打开手机上的 Luna 对准下方二维码，自动校验连通并进入聊天</p>
      <div class="qr-shell" id="qrBox">${initialSvg}</div>
      <div class="status-row">
        <span class="dot" id="statusDot"></span>
        <span id="statusText">等待手机扫码直连…</span>
      </div>
      <div class="progress-wrap"><div class="progress-bar" id="progressBar"></div></div>
      <div class="meta">
        <div>安全码：<strong id="safetyCode">${safeCode}</strong> · <span id="countdown">05:00</span> 后自动换新码</div>
        <div>${safeSummary}</div>
        ${safeNotice ? `<div style="margin-top:8px;color:var(--amber);">${safeNotice}</div>` : ''}
      </div>
      <div class="actions">
        <button id="refreshBtn" type="button">刷新二维码</button>
      </div>
    </section>
    <section class="success-panel">
      <div class="check-circle">✓</div>
      <h1 id="pairedTitle">手机已直连！</h1>
      <p class="subtitle" id="pairedSub">连接已加密保存，现在就可以在手机上开始聊天。本窗口稍后自动关闭。</p>
    </section>
  </main>
<script>
(() => {
  let expiresAt = ${Number(expiresAtMs) || Date.now() + PAIRING_TTL_MS};
  const ttlMs = ${PAIRING_TTL_MS};
  let refreshing = false;
  let paired = false;

  const card = document.getElementById('card');
  const qrBox = document.getElementById('qrBox');
  const statusText = document.getElementById('statusText');
  const safetyCodeEl = document.getElementById('safetyCode');
  const countdownEl = document.getElementById('countdown');
  const progressBar = document.getElementById('progressBar');
  const refreshBtn = document.getElementById('refreshBtn');
  const pairedTitle = document.getElementById('pairedTitle');

  function formatRemain(ms) {
    const s = Math.max(0, Math.ceil(ms / 1000));
    const m = Math.floor(s / 60);
    const r = s % 60;
    return String(m).padStart(2, '0') + ':' + String(r).padStart(2, '0');
  }

  async function refreshCode() {
    if (refreshing || paired) return;
    refreshing = true;
    statusText.textContent = '正在为你更新安全二维码…';
    try {
      const res = await fetch('/api/refresh', { method: 'POST' });
      if (res.ok) {
        const data = await res.json();
        qrBox.innerHTML = data.svg;
        safetyCodeEl.textContent = data.safetyCode;
        expiresAt = data.expiresAtMs;
        statusText.textContent = '等待手机扫码直连…';
      }
    } catch (_) {
      statusText.textContent = '刷新遇到小波动，稍后再试…';
    } finally {
      refreshing = false;
    }
  }

  refreshBtn.addEventListener('click', refreshCode);

  async function tick() {
    if (paired) return;
    const remain = expiresAt - Date.now();
    countdownEl.textContent = formatRemain(remain);
    const pct = Math.max(0, Math.min(100, (remain / ttlMs) * 100));
    progressBar.style.width = pct.toFixed(1) + '%';
    if (remain <= 15000 && !refreshing) {
      await refreshCode();
      return;
    }
    try {
      const res = await fetch('/api/status');
      if (res.ok) {
        const data = await res.json();
        if (data.paired) {
          paired = true;
          card.classList.add('paired');
          if (data.deviceLabel) {
            pairedTitle.textContent = '已连上 ' + data.deviceLabel + '！';
          }
          clearInterval(timer);
          setTimeout(() => { try { window.close(); } catch (_) {} }, 3500);
        }
      }
    } catch (_) {}
  }

  const timer = setInterval(tick, 1000);
  tick();
})();
</script>
</body>
</html>`;
}

// MARK: - 终端 4 步人话进度输出

function printHeader() {
  console.log('');
  console.log('  Luna Agent 电脑端一键安装');
  console.log('  ──────────────────────────────────────────');
}

function printStep(index, status, text) {
  const icon = status === 'done' ? '✓' : status === 'active' ? '●' : status === 'warn' ? '!' : '✗';
  console.log(`  ${icon}  [${index}/4] ${text}`);
}

// MARK: - 启动内存态配对微页 + 轮询配对成功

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

export function createPairingMicroServer({
  getState,
  getPairedStatus,
  onRefresh,
  modelNotice = null,
}) {
  const server = http.createServer(async (req, res) => {
    const addr = server.address();
    const boundPort = typeof addr === 'object' && addr ? addr.port : null;

    if (!isAllowedMicroPageHost(req.headers.host, boundPort)) {
      res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' });
      res.end('Forbidden');
      return;
    }
    if (req.method === 'POST' || req.headers.origin !== undefined) {
      if (!isAllowedMicroPageOrigin(req.headers.origin, boundPort)) {
        res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' });
        res.end('Forbidden');
        return;
      }
    }

    const reqUrl = new URL(req.url || '/', `http://127.0.0.1:${boundPort || 80}`);
    const state = getState();
    if (req.method === 'GET' && reqUrl.pathname === '/') {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
      res.end(
        buildMicroPageHTML({
          hostName: state.hostName,
          safetyCode: state.safetyCode,
          initialSvg: state.svg,
          expiresAtMs: state.expiresAtMs,
          channelSummary: state.channelSummary,
          modelNotice,
        })
      );
      return;
    }
    if (req.method === 'GET' && reqUrl.pathname === '/api/status') {
      const status = getPairedStatus();
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
      res.end(JSON.stringify({ paired: Boolean(status.paired), deviceLabel: status.deviceLabel || '' }));
      return;
    }
    if (req.method === 'POST' && reqUrl.pathname === '/api/refresh') {
      try {
        const fresh = await onRefresh();
        res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
        res.end(
          JSON.stringify({
            svg: fresh.svg,
            safetyCode: fresh.safetyCode,
            expiresAtMs: fresh.expiresAtMs,
          })
        );
      } catch (err) {
        res.writeHead(500, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify({ error: err.message }));
      }
      return;
    }
    res.writeHead(404);
    res.end('Not found');
  });
  return server;
}

async function runPairFlow(opts) {
  const port = Number(opts.port || DEFAULT_PORT);
  const probe = await probeLocalEngine(port);
  if (!probe.running) {
    console.error('\n  ✗  暂时联系不上电脑端助手引擎');
    console.error('     怎么解决：先运行 luna doctor --fix 自动拉起服务，然后再试。\n');
    process.exitCode = 1;
    return;
  }

  const tailscaleDns = detectTailscaleDNSName();
  const modelStatus = await checkModelsReady(port);
  if (!modelStatus.ready && !opts.skipModelGuide) {
    await guideFirstModelSetup({
      port,
      bin: findOpenMausBotBinary(),
      interactive: Boolean(process.stdin.isTTY && process.stdout.isTTY && !opts.once),
    });
  }
  const finalModelStatus = modelStatus.ready ? modelStatus : await checkModelsReady(port);
  const modelNotice = finalModelStatus.ready
    ? ''
    : '小贴士：连上后在设置里登录 1 个 AI 账号或填入 Key，就能马上开聊';
  const baselineSessions = await listSessions(port);
  const baselineIds = new Set(baselineSessions.map((s) => s.id));

  let currentState = null;
  let isPaired = false;
  let pairedDeviceLabel = '';

  const issueFreshPairing = async () => {
    const minted = await mintPairingCode(port, { label: 'Luna Agent', ttlMs: PAIRING_TTL_MS });
    const endpoints = collectReachableEndpoints({
      port,
      tailscaleDnsName: tailscaleDns,
      publicUrl: opts.publicUrl || minted.publicUrl || null,
    });
    if (endpoints.length === 0) {
      throw new Error('当前电脑没有检测到手机可访问的网络地址，请先连接 Wi-Fi 或开启外出通道后重试。');
    }
    const payload = buildLunaPairV3Payload({
      pairCode: minted.credential,
      expiresAt: minted.expiresAt,
      envId: probe.environmentId,
      host: probe.serverName || minted.serverName || os.hostname(),
      endpoints,
    });
    const uri = encodeLunaPairV3URI(payload);
    const svg = renderQRSvg(uri, { ecLevel: 'M', sizePx: 248 });
    const safetyCode = formatSafetyCode(minted.code, minted.credential);
    const expiresAtMs = Date.parse(minted.expiresAt) || (Date.now() + PAIRING_TTL_MS);
    const hasRemote = endpoints.some((e) => e.kind === 'tailnet' || e.kind === 'tunnel');
    const channelSummary = hasRemote
      ? '同 Wi-Fi 局域网直连 · 外出自动切加密通道'
      : '同 Wi-Fi 局域网直连（手机与电脑连同一个 Wi-Fi 即可）';
    currentState = {
      id: minted.id,
      uri,
      svg,
      safetyCode,
      expiresAtMs,
      hostName: payload.host,
      channelSummary,
      endpoints,
    };
    return currentState;
  };

  await issueFreshPairing();

  if (opts.stepOutput) {
    printStep(4, 'done', '手机配对二维码已弹出');
  }

  console.log('');
  console.log('  ✓  电脑端已就绪，二维码已弹出！');
  console.log('');
  console.log(renderQRTerminal(currentState.uri, { ecLevel: 'L', margin: 2, indent: '     ' }));
  console.log('');
  console.log('  下一步：打开手机上的 Luna，对准二维码，3 秒直连进入聊天。');
  console.log(`  🔒 安全码：${currentState.safetyCode} · ${currentState.channelSummary}`);
  console.log('');
  console.log('  以后想再看二维码，输入 luna-pair 即可。');

  if (opts.once) {
    return;
  }

  const server = createPairingMicroServer({
    getState: () => currentState,
    getPairedStatus: () => ({ paired: isPaired, deviceLabel: pairedDeviceLabel }),
    onRefresh: issueFreshPairing,
    modelNotice,
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const addr = server.address();
  const pageUrl = `http://127.0.0.1:${addr.port}/`;

  if (!opts.noOpen && process.platform === 'darwin') {
    try {
      const opener = spawn('open', [pageUrl], { detached: true, stdio: 'ignore' });
      opener.unref();
    } catch {
      // 忽略打开浏览器失败，终端二维码已作为兜底
    }
  }

  let closed = false;
  const cleanup = () => {
    if (closed) return;
    closed = true;
    clearInterval(pollTimer);
    clearTimeout(maxTimer);
    currentState = null;
    try {
      server.close();
    } catch {
      // ignore
    }
  };

  process.once('SIGINT', () => {
    cleanup();
    process.exit(0);
  });
  process.once('SIGTERM', () => {
    cleanup();
    process.exit(0);
  });

  const pollTimer = setInterval(async () => {
    try {
      const sessions = await listSessions(port);
      const newlyPaired = sessions.find((s) => s?.id && !baselineIds.has(s.id));
      if (newlyPaired) {
        isPaired = true;
        pairedDeviceLabel = newlyPaired.label || '你的手机';
        console.log(`\n  ✓  已连上 ${pairedDeviceLabel}！正在收起二维码窗口…\n`);
        setTimeout(() => {
          cleanup();
          process.exit(0);
        }, 4500);
        return;
      }
      // 过期自动静默续签（兼容纯终端无人点刷新场景）
      if (currentState && Date.now() >= currentState.expiresAtMs - 10_000) {
        await issueFreshPairing();
      }
    } catch {
      // 忽略瞬时轮询抖动
    }
  }, 1000);

  const maxTimer = setTimeout(() => {
    console.log('\n  二维码窗口已自动安全关闭，如需再次配对请输入 luna-pair。\n');
    cleanup();
    process.exit(0);
  }, MICRO_PAGE_MAX_LIFETIME_MS);
}

// MARK: - AI 模型首配检查与 Mac 防休眠检查

export async function checkModelsReady(port = DEFAULT_PORT, fetchImpl = fetchJson) {
  const inst = await fetchImpl(`http://127.0.0.1:${port}/api/instances`, {}, 2500);
  if (!inst.ok) return { ready: false, count: 0 };
  const rawList = Array.isArray(inst.body) ? inst.body : (inst.body?.instances || []);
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
    const runner = runSetupFn || ((binary) => {
      if (!binary) return false;
      const res = spawnSync(binary, ['setup'], { stdio: 'inherit' });
      return res.status === 0;
    });
    if (choice === '2') {
      console.log('\n  接下来会打开本机安全配置向导，按提示粘贴你的 API Key 即可（不会保存到任何日志）。\n');
    } else {
      console.log('\n  正在为你打开 AI 账号登录向导…\n');
    }
    const ok = runner(bin, { mode: choice === '1' ? 'login' : 'apikey', port });
    if (ok) {
      console.log('  ✓  AI 账号配置完成，继续为你弹出手机二维码！');
      return { action: choice === '1' ? 'login' : 'apikey', configured: true };
    }
    console.log('  !  暂未完成 AI 账号配置，先继续为你弹出二维码；连上后可随时在设置里补配。');
    return { action: choice === '1' ? 'login' : 'apikey', configured: false };
  }

  console.log('  !  已跳过 AI 账号配置：手机扫码连上后，在设置里登录 1 个 AI 账号或填入 Key 就能开始聊天。');
  return { action: 'skip', configured: false };
}

export function checkMacSleepPolicy({
  platform = process.platform,
  execFn = execFileSync,
} = {}) {
  if (platform !== 'darwin') {
    return {
      id: 'sleep',
      status: 'ok',
      title: '电源防休眠检查已跳过',
      detail: '如需手机随时连上电脑，请保持电脑不自动休眠',
    };
  }
  try {
    const out = execFn('pmset', ['-g', 'custom'], {
      timeout: 2000,
      stdio: ['ignore', 'pipe', 'ignore'],
      encoding: 'utf8',
    });
    // 解析 AC Power 段的 sleep 数值
    const acSection = out.split(/AC Power:/i)[1] || out;
    const match = acSection.match(/^\s*sleep\s+(\d+)/m);
    const sleepMinutes = match ? Number(match[1]) : null;
    if (sleepMinutes === 0) {
      return {
        id: 'sleep',
        status: 'ok',
        title: 'Mac 插电防休眠已开启',
        detail: '离开电脑或熄屏时，手机也能稳定保持在线',
      };
    }
    if (typeof sleepMinutes === 'number' && sleepMinutes > 0) {
      return {
        id: 'sleep',
        status: 'warn',
        title: `Mac 插电闲置 ${sleepMinutes} 分钟后会自动休眠`,
        detail: '休眠后手机会暂时连不上；建议在「系统设置 → 电池 / 节能」开启“显示器关闭时防止自动进入睡眠”',
      };
    }
  } catch {
    // 忽略 pmset 读取失败
  }
  return {
    id: 'sleep',
    status: 'warn',
    title: '建议开启 Mac 插电防休眠',
    detail: '在「系统设置 → 电池 / 节能」开启“显示器关闭时防止自动进入睡眠”，可避免熄屏后手机断连',
  };
}

// MARK: - 8 项一键体检与自愈（doctor [--fix]）

export async function runDoctorChecks({
  port = DEFAULT_PORT,
  fix = false,
  nodeVersion = process.versions.node,
  probeFn = probeLocalEngine,
  fetchFn = fetchJson,
  launchAgentsFn = inspectLaunchAgents,
  endpointsFn = collectReachableEndpoints,
  tailscaleFn = detectTailscaleDNSName,
  binaryFn = findOpenMausBotBinary,
  sleepCheckFn = checkMacSleepPolicy,
} = {}) {
  const results = [];

  // 1. Node 版本
  const nodeMajor = Number(String(nodeVersion).split('.')[0]) || 0;
  if (nodeMajor >= 24) {
    results.push({ id: 'node', status: 'ok', title: '运行环境正常', detail: `Node v${nodeVersion}` });
  } else if (nodeMajor >= 22) {
    results.push({ id: 'node', status: 'warn', title: '运行环境可用（建议升级）', detail: `当前 v${nodeVersion}，官方助手引擎推荐 24+` });
  } else {
    results.push({ id: 'node', status: 'fail', title: '运行环境版本偏低', detail: '请重新运行一键安装命令自动补齐隔离运行环境' });
  }

  // 2. 助手引擎存活
  let probe = await probeFn(port);
  const agents = launchAgentsFn();
  const hasExplicitlyDisabledAgent = agents.some((a) => a.disabled);

  if (!probe.running && fix) {
    if (hasExplicitlyDisabledAgent) {
      results.push({
        id: 'engine',
        status: 'warn',
        title: '检测到你曾主动停用电脑端助手',
        detail: '已尊重你的停用设置，不会自动拉起；如需恢复请手动启动',
      });
    } else {
      const bin = binaryFn();
      if (bin) {
        try {
          const child = spawn(bin, ['serve', '--lan', '--port', String(port)], {
            detached: true,
            stdio: 'ignore',
          });
          child.unref();
          await new Promise((r) => setTimeout(r, 2500));
          probe = await probeFn(port);
        } catch (err) {
          appendLog(`doctor fix start engine error: ${err?.message || err}`);
        }
      }
    }
  }

  if (!results.some((r) => r.id === 'engine')) {
    if (probe.running) {
      results.push({ id: 'engine', status: 'ok', title: '电脑端助手引擎在线', detail: '本机服务响应正常' });
    } else {
      results.push({
        id: 'engine',
        status: 'fail',
        title: '电脑端助手引擎未运行',
        detail: '运行 luna doctor --fix 可自动拉起，或重新执行一键安装',
      });
    }
  }

  // 3. AI 模型就绪
  if (probe.running) {
    const modelState = await checkModelsReady(port, fetchFn);
    if (modelState.ready) {
      results.push({ id: 'models', status: 'ok', title: 'AI 账号与模型已就绪', detail: `已配置 ${modelState.count} 组可用模型通道` });
    } else {
      results.push({
        id: 'models',
        status: 'warn',
        title: '还没有连上 AI 账号（暂无法回复消息）',
        detail: fix
          ? '请运行 luna setup 选择「登录已有 AI 账号」或「粘贴 API Key」，也可在手机设置里直接配置'
          : '运行 luna setup 可 1 步登录 AI 账号或粘贴 API Key，连上即可发消息',
      });
    }
  } else {
    results.push({ id: 'models', status: 'warn', title: 'AI 账号暂无法检查', detail: '需先启动电脑端助手引擎' });
  }

  // 4. 开机自启保活
  if (agents.length > 0 && !hasExplicitlyDisabledAgent) {
    results.push({ id: 'service', status: 'ok', title: '开机自动保持在线已开启', detail: '电脑重启后手机也能直接连上' });
  } else if (hasExplicitlyDisabledAgent) {
    results.push({ id: 'service', status: 'warn', title: '开机自启已被手动停用', detail: '保持停用状态，未自动改动' });
  } else {
    results.push({ id: 'service', status: 'warn', title: '尚未开启开机自动运行', detail: '重启电脑后需手动启动；重新运行 luna setup 可自动开启开机保持在线' });
  }

  // 5. 配对接口可用性
  let pairingPublicUrl = null;
  if (probe.running) {
    const pInfo = await fetchFn(`http://127.0.0.1:${port}/api/auth/pairing`, {}, 2500);
    if (pInfo.ok) {
      pairingPublicUrl = pInfo.body?.publicUrl || null;
      results.push({ id: 'pairing', status: 'ok', title: '安全扫码配对功能正常', detail: '支持 5 分钟一次性安全码' });
    } else {
      results.push({ id: 'pairing', status: 'fail', title: '安全扫码配对接口异常', detail: '请升级本机助手引擎到最新版本后重试' });
    }
  } else {
    results.push({ id: 'pairing', status: 'warn', title: '扫码配对暂无法检查', detail: '需先启动电脑端助手引擎' });
  }

  // 6. 手机可达通道（严禁 127.0.0.1）
  const tsDns = tailscaleFn();
  const endpoints = endpointsFn({ port, tailscaleDnsName: tsDns, publicUrl: pairingPublicUrl });
  if (endpoints.length > 0) {
    const hasRemote = endpoints.some((e) => e.kind === 'tailnet' || e.kind === 'tunnel');
    results.push({
      id: 'network',
      status: 'ok',
      title: hasRemote ? '局域网与外出双通道已打通' : '同 Wi-Fi 局域网直连已就绪',
      detail: `已就绪 ${endpoints.length} 条手机可达通道（已自动过滤仅本机地址）`,
    });
  } else {
    results.push({
      id: 'network',
      status: 'fail',
      title: '未找到手机可达的网络通道',
      detail: '请确认电脑已连上 Wi-Fi，或开启 Tailscale / 外出访问通道',
    });
  }

  // 7. 已连接设备概况
  if (probe.running) {
    const sessions = await fetchFn(`http://127.0.0.1:${port}/api/auth/sessions`, {}, 2500);
    const count = Array.isArray(sessions.body?.sessions) ? sessions.body.sessions.length : 0;
    results.push({
      id: 'devices',
      status: 'ok',
      title: `当前已配对 ${count} 台设备`,
      detail: count > 0 ? '随时可用 luna devices 管理或单独移除设备' : '运行 luna-pair 即可让手机扫码直连',
    });
  } else {
    results.push({ id: 'devices', status: 'warn', title: '设备列表暂无法读取', detail: '需先启动电脑端助手引擎' });
  }

  // 8. Mac 防休眠建议
  results.push(sleepCheckFn());

  return results;
}

function printDoctorResults(results) {
  console.log('');
  console.log('  Luna Agent 电脑端体检结果');
  console.log('  ──────────────────────────────────────────');
  for (const r of results) {
    const icon = r.status === 'ok' ? '✓' : r.status === 'warn' ? '!' : '✗';
    console.log(`  ${icon}  ${r.title}`);
    if (r.detail) console.log(`     ${r.detail}`);
  }
  const hasFail = results.some((r) => r.status === 'fail');
  console.log('');
  if (hasFail) {
    console.log('  建议：运行 luna doctor --fix 尝试自动修复，或按上方提示检查网络。');
  } else {
    console.log('  一切就绪！输入 luna-pair 即可弹出手机扫码二维码。');
  }
  console.log('');
}

// MARK: - 主流程（setup / status / devices）

async function runSetupFlow(opts) {
  printHeader();

  // [1/4] 环境检查
  const nodeMajor = Number(process.versions.node.split('.')[0]) || 0;
  printStep(1, nodeMajor >= 22 ? 'done' : 'warn', '电脑环境检查完成');

  // [2/4] 先探测既有实例，绝不覆盖破坏老用户配置
  const port = Number(opts.port || DEFAULT_PORT);
  const probe = await probeLocalEngine(port);
  if (probe.running) {
    printStep(2, 'done', '检测到本机已有运行中的助手引擎（已保留原配置，不覆盖）');
    printStep(3, 'done', '手机扫码直连通道已就绪');
    await runPairFlow({ ...opts, stepOutput: true });
    return;
  }

  // 未运行则尝试拉起本机 openmausbot（且先检查是否被用户主动停用）
  const agents = inspectLaunchAgents();
  if (agents.some((a) => a.disabled)) {
    printStep(2, 'warn', '检测到电脑端服务处于手动停用状态，未自动改动');
    console.log('\n  如需恢复，请手动启动助手引擎后再运行 luna-pair。\n');
    return;
  }

  const bin = findOpenMausBotBinary();
  if (!bin) {
    printStep(2, 'fail', '尚未安装助手引擎');
    console.error('\n  怎么解决：请直接运行 1 行安装命令自动完成安装。');
    process.exitCode = 1;
    return;
  }

  printStep(2, 'done', '助手引擎已装好并自动配通');
  printStep(3, 'active', '正在开启手机扫码直连通道…');

  // 安装开机保活（可选跳过）
  if (!opts.noService) {
    try {
      execFileSync(bin, ['service', 'install'], { timeout: 15_000, stdio: 'ignore' });
    } catch (err) {
      appendLog(`service install skipped: ${err?.message || err}`);
    }
  }

  // 后台启动本机服务（监听局域网可达）
  const child = spawn(bin, ['serve', '--lan', '--port', String(port)], {
    detached: true,
    stdio: 'ignore',
  });
  child.unref();

  let ready = false;
  for (let i = 0; i < 15; i += 1) {
    await new Promise((r) => setTimeout(r, 1000));
    const check = await probeLocalEngine(port);
    if (check.running) {
      ready = true;
      break;
    }
  }

  if (!ready) {
    printStep(3, 'fail', '助手引擎启动超时');
    console.error('\n  怎么解决：请运行 luna doctor --fix 查看原因并自动修复。\n');
    process.exitCode = 1;
    return;
  }

  await runPairFlow({ ...opts, stepOutput: true });
}

async function runDevicesFlow(opts) {
  const port = Number(opts.port || DEFAULT_PORT);
  if (opts.revoke) {
    const res = await fetchJson(`http://127.0.0.1:${port}/api/auth/sessions/${encodeURIComponent(opts.revoke)}`, {
      method: 'DELETE',
    });
    if (res.ok) {
      console.log('  ✓  已移除该设备的连接权限，不影响其他已连设备。');
    } else {
      console.error('  ✗  未能移除该设备，请确认设备编号是否正确。');
      process.exitCode = 1;
    }
    return;
  }
  const sessions = await listSessions(port);
  console.log('');
  console.log(`  已连接设备（共 ${sessions.length} 台）`);
  console.log('  ──────────────────────────────────────────');
  if (sessions.length === 0) {
    console.log('  暂无已连接手机，输入 luna-pair 即可扫码连接。');
  } else {
    for (const s of sessions) {
      console.log(`  •  ${s.label || '未命名设备'}  (编号: ${s.id})`);
    }
    console.log('\n  如需单独移除某台设备：luna devices --revoke <编号>');
  }
  console.log('');
}

async function runStatusFlow(opts) {
  const port = Number(opts.port || DEFAULT_PORT);
  const probe = await probeLocalEngine(port);
  const tsDns = detectTailscaleDNSName();
  const endpoints = collectReachableEndpoints({ port, tailscaleDnsName: tsDns });
  console.log('');
  console.log('  Luna Agent 电脑端状态');
  console.log('  ──────────────────────────────────────────');
  console.log(`  ${probe.running ? '✓' : '✗'}  助手引擎：${probe.running ? '在线运行中' : '未运行'}`);
  console.log(`  ${endpoints.length > 0 ? '✓' : '!'}  手机可达通道：${endpoints.length > 0 ? `${endpoints.length} 条就绪` : '未检测到可用网络'}`);
  if (probe.running) {
    const sessions = await listSessions(port);
    console.log(`  ✓  已配对手机：${sessions.length} 台`);
  }
  console.log('');
}

export function parseCLIArgs(argv) {
  const args = [...argv];
  const opts = {
    command: 'setup',
    port: DEFAULT_PORT,
    fix: false,
    noOpen: false,
    noService: false,
    once: false,
    skipModelGuide: false,
    publicUrl: null,
    revoke: null,
  };
  if (args[0] && !args[0].startsWith('-')) {
    opts.command = args.shift();
  }
  for (let i = 0; i < args.length; i += 1) {
    const a = args[i];
    if (a === '--port') {
      const rawPort = args[++i];
      if (!rawPort || !/^[1-9][0-9]*$/.test(rawPort)) {
        throw new Error(`端口号无效：${rawPort ?? '(空)'}（请填写 1 到 65535 之间的整数）`);
      }
      const parsedPort = Number(rawPort);
      if (!Number.isInteger(parsedPort) || parsedPort < 1 || parsedPort > 65535) {
        throw new Error(`端口号超出范围：${rawPort}（请填写 1 到 65535 之间的整数）`);
      }
      opts.port = parsedPort;
    }
    else if (a === '--fix') opts.fix = true;
    else if (a === '--no-open') opts.noOpen = true;
    else if (a === '--no-service' || a === '--skip-service') opts.noService = true;
    else if (a === '--once') opts.once = true;
    else if (a === '--skip-model-guide') opts.skipModelGuide = true;
    else if (a === '--public-url' && args[i + 1]) opts.publicUrl = args[++i];
    else if (a === '--revoke' && args[i + 1]) opts.revoke = args[++i];
    else if (a === '-h' || a === '--help') opts.command = 'help';
  }
  return opts;
}

function printHelp() {
  console.log(`
  Luna Agent 电脑端管理工具

  用法：
    luna setup              一键检查/启动电脑端并弹出手机扫码二维码
    luna pair               立即弹出新的 5 分钟安全配对二维码
    luna doctor [--fix]     一键 7 项体检（加 --fix 自动安全修复）
    luna status             查看电脑端运行与连接状态
    luna devices            查看已连接手机（--revoke <编号> 单独移除）

  选项：
    --port <端口>           指定本机引擎端口（默认 8799）
    --no-open               不自动弹出浏览器窗口（仅终端显示二维码）
    --no-service            跳过开机自动运行配置
`);
}

async function main() {
  const opts = parseCLIArgs(process.argv.slice(2));
  try {
    if (opts.command === 'help') {
      printHelp();
    } else if (opts.command === 'pair') {
      await runPairFlow(opts);
    } else if (opts.command === 'doctor') {
      const res = await runDoctorChecks({ port: opts.port, fix: opts.fix });
      printDoctorResults(res);
      if (res.some((r) => r.status === 'fail')) process.exitCode = 1;
    } else if (opts.command === 'status') {
      await runStatusFlow(opts);
    } else if (opts.command === 'devices') {
      await runDevicesFlow(opts);
    } else {
      await runSetupFlow(opts);
    }
  } catch (err) {
    appendLog(`CLI error: ${err?.stack || err?.message || err}`);
    console.error(`\n  ✗  ${err?.message || '操作遇到一点问题'}`);
    console.error('     怎么解决：运行 luna doctor --fix 自动体检修复，或稍后再试。\n');
    process.exitCode = 1;
  }
}

const isDirectRun = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isDirectRun) {
  main();
}
