import fs from 'node:fs';
import path from 'node:path';
import {
  defaultConfig,
  isPlainObject,
  isValidProfileId,
  MAX_ANNOUNCEMENTS,
  MAX_HISTORY,
  readJsonBody,
  redactConfig,
  safeEqual,
  sendJSON,
  validateConfigPatch,
} from './config-validation.mjs';

export function createConfigApi({ dataDir = null, tokens = null } = {}) {
  const enabled = Boolean(dataDir || (tokens && Object.keys(tokens).length > 0));
  if (!enabled) return null;

  const storeDir = dataDir ? path.resolve(dataDir) : null;
  if (storeDir) fs.mkdirSync(storeDir, { recursive: true, mode: 0o700 });

  // Memory-first caches keyed by file mtime:size signature
  const memProfiles = new Map(); // profileId -> { sig, state, dirty }
  const profileWriteQueues = new Map(); // profileId -> Promise tail
  let announcementsWriteQueue = Promise.resolve();
  let memAnnouncementsCache = { sig: null, items: [], loaded: false, dirty: false };
  let tokenMapCache = { sig: null, map: null };
  let writeSeq = 0;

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

  function statSig(file) {
    if (!file) return null;
    try {
      const st = fs.statSync(file);
      return `${st.mtimeMs}:${st.size}`;
    } catch {
      return null;
    }
  }

  function loadTokenMap() {
    const file = storeDir ? path.join(storeDir, 'tokens.json') : null;
    const sig = statSig(file) ?? 'none';
    if (tokenMapCache.map && tokenMapCache.sig === sig) {
      return tokenMapCache.map;
    }
    const map = {};
    if (tokens && isPlainObject(tokens)) {
      for (const [k, v] of Object.entries(tokens)) {
        if (typeof v === 'string' && v.trim()) map[k] = v.trim();
      }
    }
    if (file && sig !== 'none') {
      try {
        const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
        if (isPlainObject(parsed)) {
          for (const [k, v] of Object.entries(parsed)) {
            if (typeof v === 'string' && v.trim()) map[k] = v.trim();
          }
        }
      } catch (err) {
        console.warn('[config-api] malformed token file ignored:', err?.message || err);
      }
    }
    tokenMapCache = { sig, map };
    return map;
  }

  function authorize(req, profileId) {
    const auth = req.headers.authorization;
    if (typeof auth !== 'string' || !auth.startsWith('Bearer '))
      return { ok: false, status: 401, error: 'missing bearer token' };
    const provided = auth.slice(7).trim();
    const map = loadTokenMap();
    const expected = map[profileId] || map['*'];
    if (!expected) return { ok: false, status: 403, error: 'profile token not configured' };
    if (!safeEqual(provided, expected))
      return { ok: false, status: 403, error: 'invalid bearer token' };
    return { ok: true };
  }

  function profilePath(profileId) {
    return storeDir ? path.join(storeDir, `profile-${profileId}.json`) : null;
  }
  function announcementsPath() {
    return storeDir ? path.join(storeDir, 'announcements.json') : null;
  }

  // Warm up existing disk profiles & announcements into memory at startup
  if (storeDir) {
    try {
      loadTokenMap();
      const annFile = announcementsPath();
      const annSig = statSig(annFile);
      if (annSig) {
        const arr = JSON.parse(fs.readFileSync(annFile, 'utf8'));
        if (Array.isArray(arr)) {
          memAnnouncementsCache = { sig: annSig, items: arr, loaded: true };
        }
      }
      for (const name of fs.readdirSync(storeDir)) {
        const m = /^profile-([a-zA-Z0-9_-]{1,48})\.json$/.exec(name);
        if (!m) continue;
        const pid = m[1];
        const f = path.join(storeDir, name);
        const sig = statSig(f);
        if (sig) {
          try {
            const st = JSON.parse(fs.readFileSync(f, 'utf8'));
            memProfiles.set(pid, { sig, state: st });
          } catch (err) {
            console.warn(
              '[config-api] malformed profile ignored on boot:',
              pid,
              err?.message || err,
            );
          }
        }
      }
    } catch (err) {
      console.warn('[config-api] warmup skipped:', err?.message || err);
    }
  }

  function loadState(profileId) {
    const file = profilePath(profileId);
    const cached = memProfiles.get(profileId);
    if (cached?.dirty) {
      return structuredClone(cached.state);
    }
    if (!file) {
      if (cached) return structuredClone(cached.state);
      return {
        configVersion: 0,
        updatedBy: 'system',
        updatedAt: new Date().toISOString(),
        summary: '初始空白配置',
        config: defaultConfig(profileId),
        history: [],
      };
    }
    const sig = statSig(file);
    if (cached && cached.sig === sig) {
      return structuredClone(cached.state);
    }
    if (sig) {
      try {
        const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
        memProfiles.set(profileId, { sig, state: parsed, dirty: false });
        return structuredClone(parsed);
      } catch (err) {
        console.warn('[config-api] profile load fallback:', profileId, err?.message || err);
      }
    }
    if (cached) return structuredClone(cached.state);
    return {
      configVersion: 0,
      updatedBy: 'system',
      updatedAt: new Date().toISOString(),
      summary: '初始空白配置',
      config: defaultConfig(profileId),
      history: [],
    };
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
    if (file) {
      writeSeq += 1;
      const tmp = `${file}.tmp.${process.pid}.${Date.now()}.${writeSeq}`;
      try {
        await fs.promises.writeFile(tmp, JSON.stringify(cloned, null, 2), { mode: 0o600 });
        await fs.promises.rename(tmp, file);
        memProfiles.set(profileId, { sig: statSig(file), state: cloned, dirty: false });
      } catch (err) {
        if (prevEntry) memProfiles.set(profileId, prevEntry);
        else memProfiles.delete(profileId);
        try {
          await fs.promises.unlink(tmp);
        } catch (unlinkErr) {
          console.warn('[config-api] tmp cleanup failed:', unlinkErr?.message || unlinkErr);
        }
        throw err;
      }
    }
  }

  function loadAnnouncements() {
    if (memAnnouncementsCache.dirty) {
      return structuredClone(memAnnouncementsCache.items);
    }
    const file = announcementsPath();
    if (!file) {
      return structuredClone(memAnnouncementsCache.items);
    }
    const sig = statSig(file);
    if (memAnnouncementsCache.loaded && memAnnouncementsCache.sig === sig) {
      return structuredClone(memAnnouncementsCache.items);
    }
    if (sig) {
      try {
        const arr = JSON.parse(fs.readFileSync(file, 'utf8'));
        if (Array.isArray(arr)) {
          memAnnouncementsCache = { sig, items: arr, loaded: true, dirty: false };
          return structuredClone(arr);
        }
      } catch (err) {
        console.warn('[config-api] announcements load fallback:', err?.message || err);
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
    if (file) {
      writeSeq += 1;
      const tmp = `${file}.tmp.${process.pid}.${Date.now()}.${writeSeq}`;
      try {
        await fs.promises.writeFile(tmp, JSON.stringify(bounded, null, 2), { mode: 0o600 });
        await fs.promises.rename(tmp, file);
        memAnnouncementsCache = { sig: statSig(file), items: bounded, loaded: true, dirty: false };
      } catch (err) {
        memAnnouncementsCache = prevCache;
        try {
          await fs.promises.unlink(tmp);
        } catch (unlinkErr) {
          console.warn('[config-api] tmp cleanup failed:', unlinkErr?.message || unlinkErr);
        }
        throw err;
      }
    }
  }

  function validateAnnouncement(body) {
    if (!isPlainObject(body)) return { error: 'announcement must be a JSON object' };
    const id = typeof body.id === 'string' && body.id.trim() ? body.id.trim() : `ann-${Date.now()}`;
    const version = typeof body.version === 'string' ? body.version.trim() : '';
    const build = typeof body.build === 'string' ? body.build.trim() : '';
    const title = typeof body.title === 'string' ? body.title.trim() : '';
    const publishedAt =
      typeof body.publishedAt === 'string' && body.publishedAt.trim()
        ? body.publishedAt.trim()
        : new Date().toISOString();
    const actionHint = typeof body.actionHint === 'string' ? body.actionHint.trim() : '';
    const highlights = Array.isArray(body.highlights)
      ? body.highlights
          .filter((x) => typeof x === 'string' && x.trim())
          .map((x) => x.trim())
          .slice(0, 12)
      : [];
    if (!title || highlights.length === 0)
      return { error: 'title and non-empty highlights are required' };
    return { value: { id, version, build, title, publishedAt, highlights, actionHint } };
  }

  return async function handleConfigRequest(req, res) {
    let url;
    try {
      url = new URL(req.url, 'http://localhost');
    } catch {
      return false;
    }
    const pathname = url.pathname;
    if (!pathname.startsWith('/api/luna-config') && pathname !== '/api/luna-announcements')
      return false;

    const profileId = url.searchParams.get('profile') || 'default';
    if (!isValidProfileId(profileId)) {
      sendJSON(res, 400, { ok: false, error: 'invalid profile id' });
      return true;
    }

    // Announcements endpoint: GET is public (or optional token), POST requires token
    if (pathname === '/api/luna-announcements') {
      if (req.method === 'GET') {
        const items = loadAnnouncements();
        const etag = `"ann-${items.length}-${items[0]?.id ?? 'empty'}"`;
        if (req.headers['if-none-match'] === etag) {
          res.writeHead(304, { ETag: etag, 'Cache-Control': 'no-store', Connection: 'close' });
          res.end();
          return true;
        }
        sendJSON(res, 200, { ok: true, announcements: items }, { ETag: etag });
        return true;
      }
      if (req.method === 'POST') {
        const auth = authorize(req, profileId);
        if (!auth.ok) {
          sendJSON(res, auth.status, { ok: false, error: auth.error });
          return true;
        }
        let body;
        try {
          body = await readJsonBody(req);
        } catch (err) {
          sendJSON(res, err.status || 400, { ok: false, error: err.message });
          return true;
        }
        const checked = validateAnnouncement(body);
        if (checked.error) {
          sendJSON(res, 400, { ok: false, error: checked.error });
          return true;
        }
        await withAnnouncementsLock(async () => {
          const items = loadAnnouncements().filter((x) => x.id !== checked.value.id);
          items.unshift(checked.value);
          await saveAnnouncements(items);
        });
        sendJSON(res, 201, { ok: true, announcement: checked.value });
        return true;
      }
      sendJSON(res, 405, { ok: false, error: 'method not allowed' });
      return true;
    }

    // All /api/luna-config* endpoints require Bearer Token
    const auth = authorize(req, profileId);
    if (!auth.ok) {
      sendJSON(res, auth.status, { ok: false, error: auth.error });
      return true;
    }

    if (pathname === '/api/luna-config' && req.method === 'GET') {
      const state = loadState(profileId);
      const etag = `"v${state.configVersion}"`;
      if (req.headers['if-none-match'] === etag) {
        res.writeHead(304, { ETag: etag, 'Cache-Control': 'no-store', Connection: 'close' });
        res.end();
        return true;
      }
      const includeSecrets = url.searchParams.get('includeSecrets') === '1';
      sendJSON(
        res,
        200,
        {
          ok: true,
          profileId,
          configVersion: state.configVersion,
          updatedBy: state.updatedBy,
          updatedAt: state.updatedAt,
          summary: state.summary,
          config: includeSecrets ? state.config : redactConfig(state.config),
        },
        { ETag: etag },
      );
      return true;
    }

    if (pathname === '/api/luna-config' && (req.method === 'PATCH' || req.method === 'PUT')) {
      let body;
      try {
        body = await readJsonBody(req);
      } catch (err) {
        sendJSON(res, err.status || 400, { ok: false, error: err.message });
        return true;
      }
      if (!isPlainObject(body)) {
        sendJSON(res, 400, { ok: false, error: 'body must be a JSON object' });
        return true;
      }
      const rawConfig = isPlainObject(body.config) ? body.config : body;
      const updatedBy =
        typeof body.updatedBy === 'string' && body.updatedBy.trim()
          ? body.updatedBy.trim().slice(0, 64)
          : 'api';
      const summary =
        typeof body.summary === 'string' && body.summary.trim()
          ? body.summary.trim().slice(0, 160)
          : req.method === 'PUT'
            ? '全量更新配置'
            : '局部更新配置';
      const cleaned = { ...rawConfig };
      if (!isPlainObject(body.config)) {
        delete cleaned.updatedBy;
        delete cleaned.summary;
      }

      const isFull = req.method === 'PUT';
      const checked = validateConfigPatch(cleaned, { full: isFull });
      if (checked.error) {
        sendJSON(res, 400, { ok: false, error: checked.error });
        return true;
      }

      const nextState = await withProfileLock(profileId, async () => {
        const state = loadState(profileId);
        const snapshot = {
          version: state.configVersion,
          updatedBy: state.updatedBy,
          updatedAt: state.updatedAt,
          summary: state.summary,
          config: structuredClone(state.config),
        };
        const base = isFull ? defaultConfig(profileId) : structuredClone(state.config);
        const next = {
          ...base,
          ...checked.value,
          profileId,
          updatedAt: new Date().toISOString(),
          api: { ...base.api, ...(checked.value.api || {}) },
          customPaths: { ...base.customPaths, ...(checked.value.customPaths || {}) },
        };
        if (checked.value.offices !== undefined) next.offices = checked.value.offices;
        if (checked.value.employees !== undefined) next.employees = checked.value.employees;

        const history = [snapshot, ...(state.history || [])].slice(0, MAX_HISTORY);
        const updatedState = {
          configVersion: state.configVersion + 1,
          updatedBy,
          updatedAt: next.updatedAt,
          summary,
          config: next,
          history,
        };
        await saveState(profileId, updatedState);
        return updatedState;
      });
      sendJSON(
        res,
        200,
        {
          ok: true,
          profileId,
          configVersion: nextState.configVersion,
          updatedBy: nextState.updatedBy,
          updatedAt: nextState.updatedAt,
          summary: nextState.summary,
          config: redactConfig(nextState.config),
        },
        { ETag: `"v${nextState.configVersion}"` },
      );
      return true;
    }

    if (pathname === '/api/luna-config/history' && req.method === 'GET') {
      const state = loadState(profileId);
      const items = (state.history || []).map((h) => ({
        version: h.version,
        updatedBy: h.updatedBy,
        updatedAt: h.updatedAt,
        summary: h.summary,
        config: redactConfig(h.config),
      }));
      sendJSON(res, 200, {
        ok: true,
        profileId,
        currentVersion: state.configVersion,
        history: items,
      });
      return true;
    }

    if (pathname === '/api/luna-config/rollback' && req.method === 'POST') {
      let body;
      try {
        body = await readJsonBody(req);
      } catch (err) {
        sendJSON(res, err.status || 400, { ok: false, error: err.message });
        return true;
      }
      const rollbackRes = await withProfileLock(profileId, async () => {
        const state = loadState(profileId);
        const history = state.history || [];
        if (history.length === 0)
          return { errorStatus: 409, error: 'no previous version to rollback' };
        const targetVersion = body.targetVersion;
        const target = Number.isInteger(targetVersion)
          ? history.find((h) => h.version === targetVersion)
          : history[0];
        if (!target)
          return { errorStatus: 404, error: `version ${targetVersion} not found in history` };

        const updatedBy =
          typeof body.updatedBy === 'string' && body.updatedBy.trim()
            ? body.updatedBy.trim().slice(0, 64)
            : 'api';
        const now = new Date().toISOString();
        const restored = structuredClone(target.config);
        restored.updatedAt = now;
        const prevSnap = {
          version: state.configVersion,
          updatedBy: state.updatedBy,
          updatedAt: state.updatedAt,
          summary: state.summary,
          config: structuredClone(state.config),
        };
        const updatedState = {
          configVersion: state.configVersion + 1,
          updatedBy,
          updatedAt: now,
          summary: `回滚到版本 v${target.version}`,
          config: restored,
          history: [prevSnap, ...history].slice(0, MAX_HISTORY),
        };
        await saveState(profileId, updatedState);
        return { nextState: updatedState, targetVersion: target.version };
      });
      if (rollbackRes.errorStatus) {
        sendJSON(res, rollbackRes.errorStatus, { ok: false, error: rollbackRes.error });
        return true;
      }
      const { nextState, targetVersion: rolledBackTo } = rollbackRes;
      sendJSON(
        res,
        200,
        {
          ok: true,
          profileId,
          configVersion: nextState.configVersion,
          rolledBackTo,
          updatedBy: nextState.updatedBy,
          updatedAt: nextState.updatedAt,
          summary: nextState.summary,
          config: redactConfig(nextState.config),
        },
        { ETag: `"v${nextState.configVersion}"` },
      );
      return true;
    }

    sendJSON(res, 404, { ok: false, error: 'not found' });
    return true;
  };
}
