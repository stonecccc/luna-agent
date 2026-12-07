import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

const MAX_BODY_BYTES = 256 * 1024;
const MAX_HISTORY = 30;
const MAX_ANNOUNCEMENTS = 50;
const API_KEYS = new Set([
  'multicaServerURL', 'multicaWorkspaceId', 'multicaWorkspaceName', 'multicaToken',
  'groupBoardURL', 'groupBoardToken', 'relayWebSocketURL', 'relayBaseURL', 'relayAPIKey', 'relayAPIFormat',
  'remoteConfigURL', 'remoteConfigToken', 'announcementURL',
  'mausBotURL', 'mausBotToken',
]);
const SECRET_API_KEYS = new Set(['multicaToken', 'groupBoardToken', 'remoteConfigToken', 'mausBotToken', 'relayAPIKey']);
const PATH_KEYS = new Set(['vaultRoot', 'healthArchiveTool', 'healthArchiveDir', 'workbenchFile', 'recordsFile']);
const OFFICE_KEYS = new Set(['id', 'name', 'deviceLabel', 'workspaceId', 'appearanceRaw', 'isEnabled', 'note']);
const EMPLOYEE_KEYS = new Set(['id', 'officeId', 'name', 'roleRaw', 'providerSlug', 'modelId', 'isEnabled', 'note']);
const ROOT_KEYS = new Set([
  'schemaVersion', 'profileId', 'profileName', 'userNickname', 'appDisplayName',
  'updatedAt', 'api', 'offices', 'employees', 'customPaths', 'agentCatalog',
]);

function isPlainObject(v) { return Boolean(v) && typeof v === 'object' && !Array.isArray(v); }
function isValidProfileId(id) { return typeof id === 'string' && /^[a-zA-Z0-9_-]{1,48}$/.test(id); }

function defaultConfig(profileId) {
  return {
    schemaVersion: 2,
    profileId,
    profileName: '默认环境',
    userNickname: '',
    appDisplayName: 'Luna Agent',
    updatedAt: new Date().toISOString(),
    api: {
      multicaServerURL: '', multicaWorkspaceId: '', multicaWorkspaceName: '', multicaToken: '',
      groupBoardURL: '', groupBoardToken: '', relayWebSocketURL: '', relayBaseURL: '',
      remoteConfigURL: '', remoteConfigToken: '', announcementURL: '',
    },
    offices: [],
    employees: [],
    customPaths: { vaultRoot: '', healthArchiveTool: '', healthArchiveDir: '', workbenchFile: '', recordsFile: '' },
  };
}

function validateURL(key, val) {
  if (val === '') return null;
  if (typeof val !== 'string' || val.length > 512) return `invalid ${key}`;
  const isWS = key === 'relayWebSocketURL';
  if (isWS && !/^(wss?:\/\/)/i.test(val)) return `${key} must start with ws:// or wss://`;
  if (!isWS && !/^(https?:\/\/)/i.test(val)) return `${key} must start with http:// or https://`;
  try { new URL(val); } catch { return `invalid ${key}`; }
  return null;
}

function validateConfigPatch(input, { full = false } = {}) {
  if (!isPlainObject(input)) return { error: 'config must be a JSON object' };
  const out = {};
  for (const [k, v] of Object.entries(input)) {
    if (!ROOT_KEYS.has(k)) return { error: `unknown field: ${k}` };
    if (k === 'schemaVersion') {
      if (!Number.isInteger(v) || v < 1 || v > 10) return { error: 'invalid schemaVersion' };
      out.schemaVersion = v;
    } else if (['profileId', 'profileName', 'userNickname', 'appDisplayName', 'updatedAt'].includes(k)) {
      if (typeof v !== 'string' || v.length > 128) return { error: `invalid ${k}` };
      if (k === 'profileId' && !isValidProfileId(v)) return { error: 'invalid profileId' };
      out[k] = v.trim();
    } else if (k === 'api') {
      if (!isPlainObject(v)) return { error: 'api must be an object' };
      const apiOut = {};
      for (const [ak, av] of Object.entries(v)) {
        if (!API_KEYS.has(ak)) return { error: `unknown api field: ${ak}` };
        if (typeof av !== 'string' || av.length > 1024) return { error: `invalid api.${ak}` };
        const trimmed = av.trim();
        if (ak.endsWith('URL')) {
          const urlErr = validateURL(ak, trimmed);
          if (urlErr) return { error: urlErr };
        }
        apiOut[ak] = trimmed;
      }
      out.api = apiOut;
    } else if (k === 'customPaths') {
      if (!isPlainObject(v)) return { error: 'customPaths must be an object' };
      const pOut = {};
      for (const [pk, pv] of Object.entries(v)) {
        if (!PATH_KEYS.has(pk)) return { error: `unknown customPaths field: ${pk}` };
        if (typeof pv !== 'string' || pv.length > 512) return { error: `invalid customPaths.${pk}` };
        pOut[pk] = pv.trim();
      }
      out.customPaths = pOut;
    } else if (k === 'offices') {
      if (!Array.isArray(v) || v.length > 64) return { error: 'offices must be an array (max 64)' };
      const list = [];
      for (const item of v) {
        if (!isPlainObject(item)) return { error: 'each office must be an object' };
        const o = { id: '', name: '', deviceLabel: '', workspaceId: '', appearanceRaw: 'studio', isEnabled: true, note: '' };
        for (const [ok, ov] of Object.entries(item)) {
          if (!OFFICE_KEYS.has(ok)) return { error: `unknown office field: ${ok}` };
          if (ok === 'isEnabled') {
            if (typeof ov !== 'boolean') return { error: 'office.isEnabled must be boolean' };
            o.isEnabled = ov;
          } else {
            if (typeof ov !== 'string' || ov.length > 256) return { error: `invalid office.${ok}` };
            o[ok] = ov.trim();
          }
        }
        if (!o.id || !o.name) return { error: 'office requires id and name' };
        list.push(o);
      }
      out.offices = list;
    } else if (k === 'agentCatalog') {
      if (!isPlainObject(v)) return { error: 'agentCatalog must be an object' };
      const customAgents = Array.isArray(v.customAgents) ? v.customAgents.slice(0, 64).filter(isPlainObject).map((a) => ({
        id: String(a.id || '').trim().slice(0, 80),
        displayName: String(a.displayName || '').trim().slice(0, 120),
        cliPath: String(a.cliPath || '').trim().slice(0, 256),
        defaultModel: String(a.defaultModel || '').trim().slice(0, 160),
        customModels: Array.isArray(a.customModels) ? a.customModels.slice(0, 64).map((m) => String(m || '').trim()).filter(Boolean) : [],
        isEnabled: typeof a.isEnabled === 'boolean' ? a.isEnabled : true,
      })).filter((a) => a.id) : [];
      const customModelsByInstance = {};
      if (isPlainObject(v.customModelsByInstance)) {
        for (const [instId, models] of Object.entries(v.customModelsByInstance)) {
          if (Array.isArray(models)) {
            customModelsByInstance[String(instId).slice(0, 80)] = models.slice(0, 64).map((m) => String(m || '').trim()).filter(Boolean);
          }
        }
      }
      out.agentCatalog = { customAgents, customModelsByInstance, updatedAt: typeof v.updatedAt === 'string' ? v.updatedAt.slice(0, 64) : new Date().toISOString() };
    } else if (k === 'employees') {
      if (!Array.isArray(v) || v.length > 128) return { error: 'employees must be an array (max 128)' };
      const list = [];
      for (const item of v) {
        if (!isPlainObject(item)) return { error: 'each employee must be an object' };
        const e = { id: '', officeId: '', name: '', roleRaw: 'sub', providerSlug: 'codex', modelId: '', isEnabled: true, note: '' };
        for (const [ek, ev] of Object.entries(item)) {
          if (!EMPLOYEE_KEYS.has(ek)) return { error: `unknown employee field: ${ek}` };
          if (ek === 'isEnabled') {
            if (typeof ev !== 'boolean') return { error: 'employee.isEnabled must be boolean' };
            e.isEnabled = ev;
          } else {
            if (typeof ev !== 'string' || ev.length > 256) return { error: `invalid employee.${ek}` };
            e[ek] = ev.trim();
          }
        }
        if (!e.id || !e.officeId || !e.name) return { error: 'employee requires id, officeId and name' };
        list.push(e);
      }
      out.employees = list;
    }
  }
  if (full && !out.api) out.api = {};
  return { value: out };
}

function redactConfig(cfg) {
  const copy = structuredClone(cfg);
  if (copy.api) {
    for (const k of SECRET_API_KEYS) {
      if (copy.api[k]) copy.api[k] = '***';
    }
  }
  return copy;
}

function safeEqual(a, b) {
  const ab = Buffer.from(String(a), 'utf8');
  const bb = Buffer.from(String(b), 'utf8');
  if (ab.length !== bb.length || ab.length === 0) return false;
  return crypto.timingSafeEqual(ab, bb);
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', chunk => {
      total += chunk.length;
      if (total > MAX_BODY_BYTES) {
        reject(Object.assign(new Error('payload too large'), { status: 413 }));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8').trim();
      if (!raw) return resolve({});
      try { resolve(JSON.parse(raw)); } catch { reject(Object.assign(new Error('invalid JSON'), { status: 400 })); }
    });
    req.on('error', () => reject(Object.assign(new Error('read error'), { status: 400 })));
  });
}

function sendJSON(res, status, payload, extraHeaders = {}) {
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    Connection: 'close',
    ...extraHeaders,
  });
  res.end(payload === null ? '' : JSON.stringify(payload));
}

export function createConfigApi({ dataDir = null, tokens = null } = {}) {
  const enabled = Boolean(dataDir || (tokens && Object.keys(tokens).length > 0));
  if (!enabled) return null;

  const storeDir = dataDir ? path.resolve(dataDir) : null;
  if (storeDir) fs.mkdirSync(storeDir, { recursive: true, mode: 0o700 });

  const memProfiles = new Map();
  let memAnnouncements = [];

  function loadTokenMap() {
    const map = {};
    if (tokens && isPlainObject(tokens)) {
      for (const [k, v] of Object.entries(tokens)) {
        if (typeof v === 'string' && v.trim()) map[k] = v.trim();
      }
    }
    if (storeDir) {
      const file = path.join(storeDir, 'tokens.json');
      if (fs.existsSync(file)) {
        try {
          const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
          if (isPlainObject(parsed)) {
            for (const [k, v] of Object.entries(parsed)) {
              if (typeof v === 'string' && v.trim()) map[k] = v.trim();
            }
          }
        } catch { /* ignore malformed disk token file */ }
      }
    }
    return map;
  }

  function authorize(req, profileId) {
    const auth = req.headers.authorization;
    if (typeof auth !== 'string' || !auth.startsWith('Bearer ')) return { ok: false, status: 401, error: 'missing bearer token' };
    const provided = auth.slice(7).trim();
    const map = loadTokenMap();
    const expected = map[profileId] || map['*'];
    if (!expected) return { ok: false, status: 403, error: 'profile token not configured' };
    if (!safeEqual(provided, expected)) return { ok: false, status: 403, error: 'invalid bearer token' };
    return { ok: true };
  }

  function profilePath(profileId) { return storeDir ? path.join(storeDir, `profile-${profileId}.json`) : null; }
  function announcementsPath() { return storeDir ? path.join(storeDir, 'announcements.json') : null; }

  function loadState(profileId) {
    const file = profilePath(profileId);
    if (file && fs.existsSync(file)) {
      try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { /* fall through */ }
    }
    if (memProfiles.has(profileId)) return structuredClone(memProfiles.get(profileId));
    return { configVersion: 0, updatedBy: 'system', updatedAt: new Date().toISOString(), summary: '初始空白配置', config: defaultConfig(profileId), history: [] };
  }

  function saveState(profileId, state) {
    memProfiles.set(profileId, structuredClone(state));
    const file = profilePath(profileId);
    if (file) {
      const tmp = `${file}.tmp.${process.pid}.${Date.now()}`;
      fs.writeFileSync(tmp, JSON.stringify(state, null, 2), { mode: 0o600 });
      fs.renameSync(tmp, file);
    }
  }

  function loadAnnouncements() {
    const file = announcementsPath();
    if (file && fs.existsSync(file)) {
      try {
        const arr = JSON.parse(fs.readFileSync(file, 'utf8'));
        if (Array.isArray(arr)) return arr;
      } catch { /* fall through */ }
    }
    return structuredClone(memAnnouncements);
  }

  function saveAnnouncements(items) {
    const bounded = items.slice(0, MAX_ANNOUNCEMENTS);
    memAnnouncements = structuredClone(bounded);
    const file = announcementsPath();
    if (file) {
      const tmp = `${file}.tmp.${process.pid}.${Date.now()}`;
      fs.writeFileSync(tmp, JSON.stringify(bounded, null, 2), { mode: 0o600 });
      fs.renameSync(tmp, file);
    }
  }

  function validateAnnouncement(body) {
    if (!isPlainObject(body)) return { error: 'announcement must be a JSON object' };
    const id = typeof body.id === 'string' && body.id.trim() ? body.id.trim() : `ann-${Date.now()}`;
    const version = typeof body.version === 'string' ? body.version.trim() : '';
    const build = typeof body.build === 'string' ? body.build.trim() : '';
    const title = typeof body.title === 'string' ? body.title.trim() : '';
    const publishedAt = typeof body.publishedAt === 'string' && body.publishedAt.trim() ? body.publishedAt.trim() : new Date().toISOString();
    const actionHint = typeof body.actionHint === 'string' ? body.actionHint.trim() : '';
    const highlights = Array.isArray(body.highlights)
      ? body.highlights.filter(x => typeof x === 'string' && x.trim()).map(x => x.trim()).slice(0, 12)
      : [];
    if (!title || highlights.length === 0) return { error: 'title and non-empty highlights are required' };
    return { value: { id, version, build, title, publishedAt, highlights, actionHint } };
  }

  return async function handleConfigRequest(req, res) {
    let url;
    try { url = new URL(req.url, 'http://localhost'); } catch { return false; }
    const pathname = url.pathname;
    if (!pathname.startsWith('/api/luna-config') && pathname !== '/api/luna-announcements') return false;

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
        if (!auth.ok) { sendJSON(res, auth.status, { ok: false, error: auth.error }); return true; }
        let body;
        try { body = await readJsonBody(req); } catch (err) { sendJSON(res, err.status || 400, { ok: false, error: err.message }); return true; }
        const checked = validateAnnouncement(body);
        if (checked.error) { sendJSON(res, 400, { ok: false, error: checked.error }); return true; }
        const items = loadAnnouncements().filter(x => x.id !== checked.value.id);
        items.unshift(checked.value);
        saveAnnouncements(items);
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
      sendJSON(res, 200, {
        ok: true,
        profileId,
        configVersion: state.configVersion,
        updatedBy: state.updatedBy,
        updatedAt: state.updatedAt,
        summary: state.summary,
        config: includeSecrets ? state.config : redactConfig(state.config),
      }, { ETag: etag });
      return true;
    }

    if (pathname === '/api/luna-config' && (req.method === 'PATCH' || req.method === 'PUT')) {
      let body;
      try { body = await readJsonBody(req); } catch (err) { sendJSON(res, err.status || 400, { ok: false, error: err.message }); return true; }
      if (!isPlainObject(body)) { sendJSON(res, 400, { ok: false, error: 'body must be a JSON object' }); return true; }
      const rawConfig = isPlainObject(body.config) ? body.config : body;
      const updatedBy = typeof body.updatedBy === 'string' && body.updatedBy.trim() ? body.updatedBy.trim().slice(0, 64) : 'api';
      const summary = typeof body.summary === 'string' && body.summary.trim() ? body.summary.trim().slice(0, 160) : (req.method === 'PUT' ? '全量更新配置' : '局部更新配置');
      const cleaned = { ...rawConfig };
      if (!isPlainObject(body.config)) { delete cleaned.updatedBy; delete cleaned.summary; }

      const isFull = req.method === 'PUT';
      const checked = validateConfigPatch(cleaned, { full: isFull });
      if (checked.error) { sendJSON(res, 400, { ok: false, error: checked.error }); return true; }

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
      const nextState = {
        configVersion: state.configVersion + 1,
        updatedBy,
        updatedAt: next.updatedAt,
        summary,
        config: next,
        history,
      };
      saveState(profileId, nextState);
      sendJSON(res, 200, {
        ok: true,
        profileId,
        configVersion: nextState.configVersion,
        updatedBy: nextState.updatedBy,
        updatedAt: nextState.updatedAt,
        summary: nextState.summary,
        config: redactConfig(nextState.config),
      }, { ETag: `"v${nextState.configVersion}"` });
      return true;
    }

    if (pathname === '/api/luna-config/history' && req.method === 'GET') {
      const state = loadState(profileId);
      const items = (state.history || []).map(h => ({
        version: h.version,
        updatedBy: h.updatedBy,
        updatedAt: h.updatedAt,
        summary: h.summary,
        config: redactConfig(h.config),
      }));
      sendJSON(res, 200, { ok: true, profileId, currentVersion: state.configVersion, history: items });
      return true;
    }

    if (pathname === '/api/luna-config/rollback' && req.method === 'POST') {
      let body;
      try { body = await readJsonBody(req); } catch (err) { sendJSON(res, err.status || 400, { ok: false, error: err.message }); return true; }
      const state = loadState(profileId);
      const history = state.history || [];
      if (history.length === 0) { sendJSON(res, 409, { ok: false, error: 'no previous version to rollback' }); return true; }
      const targetVersion = body.targetVersion;
      const target = Number.isInteger(targetVersion) ? history.find(h => h.version === targetVersion) : history[0];
      if (!target) { sendJSON(res, 404, { ok: false, error: `version ${targetVersion} not found in history` }); return true; }

      const updatedBy = typeof body.updatedBy === 'string' && body.updatedBy.trim() ? body.updatedBy.trim().slice(0, 64) : 'api';
      const now = new Date().toISOString();
      const restored = structuredClone(target.config);
      restored.updatedAt = now;
      const prevSnap = { version: state.configVersion, updatedBy: state.updatedBy, updatedAt: state.updatedAt, summary: state.summary, config: structuredClone(state.config) };
      const nextState = {
        configVersion: state.configVersion + 1,
        updatedBy,
        updatedAt: now,
        summary: `回滚到版本 v${target.version}`,
        config: restored,
        history: [prevSnap, ...history].slice(0, MAX_HISTORY),
      };
      saveState(profileId, nextState);
      sendJSON(res, 200, {
        ok: true,
        profileId,
        configVersion: nextState.configVersion,
        rolledBackTo: target.version,
        updatedBy: nextState.updatedBy,
        updatedAt: nextState.updatedAt,
        summary: nextState.summary,
        config: redactConfig(nextState.config),
      }, { ETag: `"v${nextState.configVersion}"` });
      return true;
    }

    sendJSON(res, 404, { ok: false, error: 'not found' });
    return true;
  };
}
