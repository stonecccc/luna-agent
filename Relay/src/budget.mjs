import { isIP } from 'node:net';

export function canonicalIp(ip) {
  if (typeof ip !== 'string' || ip.length > 45 || ip.includes('%')) return null;
  switch (isIP(ip)) {
    case 4:
      return ip;
    case 6: {
      const v6 = new URL(`http://[${ip}]/`).hostname.slice(1, -1);
      const match = /^::ffff:([a-f0-9]+):([a-f0-9]+)$/.exec(v6);
      if (!match) return v6;
      const [hi, lo] = match.slice(1).map((n) => parseInt(n, 16));
      return [hi >>> 8, hi & 255, lo >>> 8, lo & 255].join('.');
    }
    default:
      return null;
  }
}

// [tokens per second, maximum burst]. No waiting requests and no per-key timers.
const defaults = {
  global: { joins: [4, 16], bytes: [512 * 1024, 1024 * 1024], messages: [128, 256] },
  ip: { joins: [1, 8], bytes: [128 * 1024, 512 * 1024], messages: [32, 64] },
};
const positive = (n) => Number.isSafeInteger(n) && n >= 1 && n <= 2 ** 31 - 1;
const record = (x) => x !== null && typeof x === 'object' && !Array.isArray(x);
function checkKeys(obj, keys) {
  if (!record(obj) || Object.keys(obj).some((k) => !keys.includes(k)))
    throw new Error('invalid relay budget');
}
function limits(scope, overrides) {
  checkKeys(overrides, Object.keys(defaults[scope]));
  const result = { ...defaults[scope], ...overrides };
  for (const pair of Object.values(result)) {
    if (!Array.isArray(pair) || pair.length !== 2 || !pair.every(positive))
      throw new Error('invalid relay budget');
  }
  return result;
}
function buckets(limits, now) {
  return Object.fromEntries(
    Object.entries(limits).map(([k, [rate, cap]]) => [k, { rate, cap, tokens: cap, last: now }]),
  );
}
function enough(b, cost, now) {
  b.tokens = Math.min(b.cap, b.tokens + ((now - b.last) * b.rate) / 1000);
  b.last = now;
  return b.tokens >= cost;
}

export class Budget {
  constructor(options = {}, clock = () => performance.now()) {
    checkKeys(options, ['global', 'ip', 'maxIpKeys', 'ipIdleMs']);
    const { global = {}, ip = {}, maxIpKeys = 512, ipIdleMs = 60000 } = options;
    if (!positive(maxIpKeys) || !positive(ipIdleMs)) throw new Error('invalid IP key budget');
    this.clock = clock;
    this.global = buckets(limits('global', global), clock());
    this.ip = limits('ip', ip);
    this.keys = new Map();
    this.maxKeys = maxIpKeys;
    this.interval = Math.min(30000, ipIdleMs);
    // Eviction must never create fresh tokens faster than the original key would refill.
    this.retainMs = ipIdleMs;
  }
  join(ip) {
    const now = this.clock();
    if (!enough(this.global.joins, 1, now)) return { status: 429 };
    let key = this.keys.get(ip);
    if (!key) {
      if (this.keys.size >= this.maxKeys) return { status: 503 };
      key = { active: 0, touched: now, buckets: buckets(this.ip, now) };
      this.keys.set(ip, key);
    }
    key.touched = now;
    if (!enough(key.buckets.joins, 1, now)) return { status: 429 };
    this.global.joins.tokens--;
    key.buckets.joins.tokens--;
    return { status: 101, key };
  }
  open(key) {
    key.active++;
  }
  closed(key) {
    key.active--;
    key.touched = this.clock();
  }
  transfer(source, destination, bytes) {
    const now = this.clock();
    const groups = [this.global, source.buckets];
    if (destination && destination !== source) groups.push(destination.buckets);
    for (const g of groups) {
      if (!enough(g.messages, 1, now) || !enough(g.bytes, bytes, now)) return false;
    }
    for (const g of groups) {
      g.messages.tokens--;
      g.bytes.tokens -= bytes;
    }
    return true;
  }
  prune() {
    const now = this.clock();
    for (const [ip, key] of this.keys) {
      if (
        !key.active &&
        key.touched <= now - this.retainMs &&
        Object.values(key.buckets).every((bucket) => enough(bucket, bucket.cap, now))
      )
        this.keys.delete(ip);
    }
  }
}
