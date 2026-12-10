import fs from 'node:fs';
import path from 'node:path';
import { defaultConfig, isPlainObject, MAX_ANNOUNCEMENTS } from './config-validation.mjs';

function statSig(file) {
  if (!file) return null;
  try {
    const st = fs.statSync(file);
    return `${st.mtimeMs}:${st.size}`;
  } catch {
    return null;
  }
}

function mergeStringMap(target, source) {
  if (!isPlainObject(source)) return;
  for (const [k, v] of Object.entries(source)) {
    if (typeof v === 'string' && v.trim()) target[k] = v.trim();
  }
}

function readJsonSafe(file, warnLabel) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch (err) {
    console.warn(`[config-api] ${warnLabel}:`, err?.message || err);
    return null;
  }
}

function createInitialState(profileId) {
  return {
    configVersion: 0,
    updatedBy: 'system',
    updatedAt: new Date().toISOString(),
    summary: '初始空白配置',
    config: defaultConfig(profileId),
    history: [],
  };
}

export function createConfigStorage({ dataDir = null, tokens = null } = {}) {
  const storeDir = dataDir ? path.resolve(dataDir) : null;
  if (storeDir) fs.mkdirSync(storeDir, { recursive: true, mode: 0o700 });

  const memProfiles = new Map();
  const profileWriteQueues = new Map();
  let announcementsWriteQueue = Promise.resolve();
  let memAnnouncementsCache = { sig: null, items: [], loaded: false, dirty: false };
  let tokenMapCache = { sig: null, map: null };
  let writeSeq = 0;

  const profilePath = (profileId) =>
    storeDir ? path.join(storeDir, `profile-${profileId}.json`) : null;
  const announcementsPath = () => (storeDir ? path.join(storeDir, 'announcements.json') : null);

  async function atomicWriteJson(file, payload) {
    writeSeq += 1;
    const tmp = `${file}.tmp.${process.pid}.${Date.now()}.${writeSeq}`;
    try {
      await fs.promises.writeFile(tmp, JSON.stringify(payload, null, 2), { mode: 0o600 });
      await fs.promises.rename(tmp, file);
    } catch (err) {
      try {
        await fs.promises.unlink(tmp);
      } catch (unlinkErr) {
        console.warn('[config-api] tmp cleanup failed:', unlinkErr?.message || unlinkErr);
      }
      throw err;
    }
  }

  async function withProfileLock(profileId, fn) {
    const prev = profileWriteQueues.get(profileId) || Promise.resolve();
    let release;
    const gate = new Promise((resolve) => {
      release = resolve;
    });
    const tail = prev.then(() => gate);
    profileWriteQueues.set(profileId, tail);
    await prev;
    try {
      return await fn();
    } finally {
      release();
      if (profileWriteQueues.get(profileId) === tail) {
        profileWriteQueues.delete(profileId);
      }
    }
  }

  async function withAnnouncementsLock(fn) {
    const prev = announcementsWriteQueue;
    let release;
    const gate = new Promise((resolve) => {
      release = resolve;
    });
    announcementsWriteQueue = prev.then(() => gate);
    await prev;
    try {
      return await fn();
    } finally {
      release();
    }
  }

  function loadTokenMap() {
    const file = storeDir ? path.join(storeDir, 'tokens.json') : null;
    const sig = statSig(file) ?? 'none';
    if (tokenMapCache.map && tokenMapCache.sig === sig) {
      return tokenMapCache.map;
    }
    const map = {};
    mergeStringMap(map, tokens);
    if (file && sig !== 'none') {
      mergeStringMap(map, readJsonSafe(file, 'malformed token file ignored'));
    }
    tokenMapCache = { sig, map };
    return map;
  }

  function warmupAnnouncements() {
    const annFile = announcementsPath();
    const annSig = statSig(annFile);
    if (!annSig) return;
    const arr = readJsonSafe(annFile, 'announcements warmup skipped');
    if (Array.isArray(arr)) {
      memAnnouncementsCache = { sig: annSig, items: arr, loaded: true, dirty: false };
    }
  }

  function warmupProfiles() {
    for (const name of fs.readdirSync(storeDir)) {
      const m = /^profile-([a-zA-Z0-9_-]{1,48})\.json$/.exec(name);
      if (!m) continue;
      const pid = m[1];
      const f = path.join(storeDir, name);
      const sig = statSig(f);
      if (!sig) continue;
      const st = readJsonSafe(f, `malformed profile ignored on boot (${pid})`);
      if (st) memProfiles.set(pid, { sig, state: st, dirty: false });
    }
  }

  if (storeDir) {
    try {
      loadTokenMap();
      warmupAnnouncements();
      warmupProfiles();
    } catch (err) {
      console.warn('[config-api] warmup skipped:', err?.message || err);
    }
  }

  function loadStateFromDisk(profileId, file) {
    const sig = statSig(file);
    const cached = memProfiles.get(profileId);
    if (cached && cached.sig === sig) return structuredClone(cached.state);
    if (sig) {
      const parsed = readJsonSafe(file, `profile load fallback (${profileId})`);
      if (parsed) {
        memProfiles.set(profileId, { sig, state: parsed, dirty: false });
        return structuredClone(parsed);
      }
    }
    return cached ? structuredClone(cached.state) : createInitialState(profileId);
  }

  function loadState(profileId) {
    const file = profilePath(profileId);
    const cached = memProfiles.get(profileId);
    if (cached?.dirty) return structuredClone(cached.state);
    if (!file) return cached ? structuredClone(cached.state) : createInitialState(profileId);
    return loadStateFromDisk(profileId, file);
  }

  async function saveState(profileId, state) {
    const cloned = structuredClone(state);
    const file = profilePath(profileId);
    const prevEntry = memProfiles.get(profileId);
    memProfiles.set(profileId, {
      sig: prevEntry?.sig ?? null,
      state: cloned,
      dirty: Boolean(file),
    });
    if (!file) return;
    try {
      await atomicWriteJson(file, cloned);
      memProfiles.set(profileId, { sig: statSig(file), state: cloned, dirty: false });
    } catch (err) {
      if (prevEntry) memProfiles.set(profileId, prevEntry);
      else memProfiles.delete(profileId);
      throw err;
    }
  }

  function loadAnnouncements() {
    if (memAnnouncementsCache.dirty) return structuredClone(memAnnouncementsCache.items);
    const file = announcementsPath();
    if (!file) return structuredClone(memAnnouncementsCache.items);

    const sig = statSig(file);
    if (memAnnouncementsCache.loaded && memAnnouncementsCache.sig === sig) {
      return structuredClone(memAnnouncementsCache.items);
    }
    if (sig) {
      const arr = readJsonSafe(file, 'announcements load fallback');
      if (Array.isArray(arr)) {
        memAnnouncementsCache = { sig, items: arr, loaded: true, dirty: false };
        return structuredClone(arr);
      }
    }
    return structuredClone(memAnnouncementsCache.items);
  }

  async function saveAnnouncements(items) {
    const bounded = structuredClone(items.slice(0, MAX_ANNOUNCEMENTS));
    const file = announcementsPath();
    const prevCache = memAnnouncementsCache;
    memAnnouncementsCache = {
      sig: prevCache.sig,
      items: bounded,
      loaded: true,
      dirty: Boolean(file),
    };
    if (!file) return;
    try {
      await atomicWriteJson(file, bounded);
      memAnnouncementsCache = { sig: statSig(file), items: bounded, loaded: true, dirty: false };
    } catch (err) {
      memAnnouncementsCache = prevCache;
      throw err;
    }
  }

  return {
    withProfileLock,
    withAnnouncementsLock,
    loadTokenMap,
    loadState,
    saveState,
    loadAnnouncements,
    saveAnnouncements,
  };
}
