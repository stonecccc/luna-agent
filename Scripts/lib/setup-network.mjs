import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export const DEFAULT_PORT = 8799;
const LOG_FILE = path.join(os.tmpdir(), 'luna-setup.log');

export function redactSecrets(text) {
  return String(text || '')
    .replace(/omb_pair_[A-Za-z0-9_-]+/g, 'omb_pair_[REDACTED]')
    .replace(/Bearer\s+[A-Za-z0-9._-]+/gi, 'Bearer [REDACTED]')
    .replace(
      /"(credential|token|mausBotToken|pairCode|apiKey)"\s*:\s*"[^"]*"/gi,
      '"$1":"[REDACTED]"',
    );
}

export function appendLog(line) {
  try {
    const entry = `[${new Date().toISOString()}] ${redactSecrets(line)}\n`;
    fs.appendFileSync(LOG_FILE, entry, { mode: 0o600 });
  } catch (err) {
    if (process.env.LUNA_DEBUG) {
      console.error('[luna-setup] log write failed:', err?.message || err);
    }
  }
}

export async function fetchJson(url, options = {}, timeoutMs = 4000) {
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

export function isLoopbackOrInvalidHost(rawHost) {
  if (!rawHost || typeof rawHost !== 'string') return true;
  const host = rawHost
    .trim()
    .toLowerCase()
    .replace(/^\[|\]$/g, '');
  if (!host) return true;
  if (host === 'localhost' || host === '::1' || host === '0.0.0.0' || host === '::') return true;
  if (host.endsWith('.localhost')) return true;
  if (/^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(host)) return true;
  if (/^169\.254\.\d{1,3}\.\d{1,3}$/.test(host)) return true;
  return /^fe80:/i.test(host);
}

export function isPrivateIPv4(ip) {
  if (typeof ip !== 'string') return false;
  const parts = ip.split('.').map(Number);
  if (parts.length !== 4 || parts.some((n) => !Number.isInteger(n) || n < 0 || n > 255)) {
    return false;
  }
  const [a, b] = parts;
  return a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168);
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
    if (!isPrivateIPv4(h) && !h.endsWith('.local')) return null;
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
    const rawDns = String(parsed?.Self?.DNSName || '')
      .replace(/\.$/, '')
      .trim();
    return rawDns.includes('.') ? rawDns : null;
  } catch {
    return null;
  }
}

function ifacePriorityScore(name) {
  if (name === 'en0') return 0;
  if (name === 'en1') return 1;
  return name.startsWith('en') ? 2 : 5;
}

function collectLanCandidates(networkInterfaces, port, pushCandidate) {
  const ifaceEntries = Object.entries(networkInterfaces || {}).sort(
    ([a], [b]) => ifacePriorityScore(a) - ifacePriorityScore(b),
  );
  let lanPriority = 10;
  for (const [, addrs] of ifaceEntries) {
    for (const addr of addrs || []) {
      const isIPv4 = addr.family === 'IPv4' || addr.family === 4;
      if (!isIPv4 || addr.internal || !isPrivateIPv4(addr.address)) continue;
      pushCandidate('lan', `http://${addr.address}:${port}`, lanPriority);
      lanPriority += 1;
    }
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

  collectLanCandidates(networkInterfaces, port, pushCandidate);

  const cleanHost = String(hostname || '')
    .trim()
    .replace(/\.local$/i, '')
    .replace(/[^A-Za-z0-9-]/g, '-');
  if (cleanHost && !isLoopbackOrInvalidHost(cleanHost)) {
    pushCandidate('bonjour', `http://${cleanHost}.local:${port}`, 20);
  }

  if (tailscaleDnsName) {
    const dns = String(tailscaleDnsName)
      .replace(/\.$/, '')
      .replace(/^https?:\/\//i, '');
    pushCandidate('tailnet', `https://${dns}`, 30);
  }

  if (publicUrl) {
    pushCandidate('tunnel', publicUrl, 40);
  }

  for (const item of extraEndpoints) {
    if (item && typeof item === 'object' && item.url) {
      pushCandidate(item.kind || 'public', item.url, Number(item.p) || 50);
    }
  }

  return candidates.sort((a, b) => a.p - b.p);
}
