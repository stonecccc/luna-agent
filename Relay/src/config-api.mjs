import { createConfigStorage } from './config-storage.mjs';
import {
  defaultConfig,
  isPlainObject,
  isValidProfileId,
  MAX_HISTORY,
  readJsonBody,
  redactConfig,
  safeEqual,
  sendJSON,
  validateAnnouncement,
  validateConfigPatch,
} from './config-validation.mjs';

function sendNotModified(res, etag) {
  res.writeHead(304, { ETag: etag, 'Cache-Control': 'no-store', Connection: 'close' });
  res.end();
}

async function readBodyOrReply(req, res) {
  try {
    return { ok: true, body: await readJsonBody(req) };
  } catch (err) {
    sendJSON(res, err.status || 400, { ok: false, error: err.message });
    return { ok: false };
  }
}

function extractUpdatedBy(body) {
  return typeof body.updatedBy === 'string' && body.updatedBy.trim()
    ? body.updatedBy.trim().slice(0, 64)
    : 'api';
}

function extractUpdateSummary(body, isFull) {
  if (typeof body.summary === 'string' && body.summary.trim()) {
    return body.summary.trim().slice(0, 160);
  }
  return isFull ? '全量更新配置' : '局部更新配置';
}

function buildConfigResponse(profileId, state, { includeSecrets = false, extra = {} } = {}) {
  return {
    ok: true,
    profileId,
    configVersion: state.configVersion,
    ...extra,
    updatedBy: state.updatedBy,
    updatedAt: state.updatedAt,
    summary: state.summary,
    config: includeSecrets ? state.config : redactConfig(state.config),
  };
}

function createSnapshot(state) {
  return {
    version: state.configVersion,
    updatedBy: state.updatedBy,
    updatedAt: state.updatedAt,
    summary: state.summary,
    config: structuredClone(state.config),
  };
}

function mergeUiConfigSection(baseUi, patchUi) {
  if (patchUi === null) return undefined;
  const merged = isPlainObject(baseUi) ? structuredClone(baseUi) : {};
  for (const [sec, val] of Object.entries(patchUi)) {
    merged[sec] = isPlainObject(merged[sec]) ? { ...merged[sec], ...val } : structuredClone(val);
  }
  return merged;
}

function mergeNextConfig(state, patchValue, profileId, isFull) {
  const base = isFull ? defaultConfig(profileId) : structuredClone(state.config);
  const next = {
    ...base,
    ...patchValue,
    profileId,
    updatedAt: new Date().toISOString(),
    api: { ...base.api, ...(patchValue.api || {}) },
    customPaths: { ...base.customPaths, ...(patchValue.customPaths || {}) },
  };
  if (patchValue.offices !== undefined) next.offices = patchValue.offices;
  if (patchValue.employees !== undefined) next.employees = patchValue.employees;
  if (patchValue.uiConfig !== undefined) {
    const mergedUi = mergeUiConfigSection(base.uiConfig, patchValue.uiConfig);
    if (mergedUi === undefined) delete next.uiConfig;
    else next.uiConfig = mergedUi;
  }
  return next;
}

function resolveRollbackTarget(history, targetVersion) {
  if (history.length === 0) {
    return { errorStatus: 409, error: 'no previous version to rollback' };
  }
  const target = Number.isInteger(targetVersion)
    ? history.find((h) => h.version === targetVersion)
    : history[0];
  if (!target) {
    return { errorStatus: 404, error: `version ${targetVersion} not found in history` };
  }
  return { target };
}

function parseRequestUrl(rawUrl) {
  try {
    return new URL(rawUrl, 'http://localhost');
  } catch {
    return null;
  }
}

export function createConfigApi({ dataDir = null, tokens = null } = {}) {
  const enabled = Boolean(dataDir || (tokens && Object.keys(tokens).length > 0));
  if (!enabled) return null;

  const storage = createConfigStorage({ dataDir, tokens });

  function authorize(req, profileId) {
    const auth = req.headers.authorization;
    if (typeof auth !== 'string' || !auth.startsWith('Bearer ')) {
      return { ok: false, status: 401, error: 'missing bearer token' };
    }
    const provided = auth.slice(7).trim();
    const map = storage.loadTokenMap();
    const expected = map[profileId] || map['*'];
    if (!expected) return { ok: false, status: 403, error: 'profile token not configured' };
    if (!safeEqual(provided, expected)) {
      return { ok: false, status: 403, error: 'invalid bearer token' };
    }
    return { ok: true };
  }

  async function handleAnnouncements(req, res, profileId) {
    if (req.method === 'GET') {
      const items = storage.loadAnnouncements();
      const etag = `"ann-${items.length}-${items[0]?.id ?? 'empty'}"`;
      if (req.headers['if-none-match'] === etag) {
        sendNotModified(res, etag);
        return true;
      }
      sendJSON(res, 200, { ok: true, announcements: items }, { ETag: etag });
      return true;
    }
    if (req.method !== 'POST') {
      sendJSON(res, 405, { ok: false, error: 'method not allowed' });
      return true;
    }
    const auth = authorize(req, profileId);
    if (!auth.ok) {
      sendJSON(res, auth.status, { ok: false, error: auth.error });
      return true;
    }
    const parsed = await readBodyOrReply(req, res);
    if (!parsed.ok) return true;
    const checked = validateAnnouncement(parsed.body);
    if (checked.error) {
      sendJSON(res, 400, { ok: false, error: checked.error });
      return true;
    }
    await storage.withAnnouncementsLock(async () => {
      const items = storage.loadAnnouncements().filter((x) => x.id !== checked.value.id);
      items.unshift(checked.value);
      await storage.saveAnnouncements(items);
    });
    sendJSON(res, 201, { ok: true, announcement: checked.value });
    return true;
  }

  function handleGetConfig(req, res, url, profileId) {
    const state = storage.loadState(profileId);
    const etag = `"v${state.configVersion}"`;
    if (req.headers['if-none-match'] === etag) {
      sendNotModified(res, etag);
      return true;
    }
    const includeSecrets = url.searchParams.get('includeSecrets') === '1';
    sendJSON(res, 200, buildConfigResponse(profileId, state, { includeSecrets }), { ETag: etag });
    return true;
  }

  async function handleUpdateConfig(req, res, _url, profileId) {
    const parsed = await readBodyOrReply(req, res);
    if (!parsed.ok) return true;
    const { body } = parsed;
    if (!isPlainObject(body)) {
      sendJSON(res, 400, { ok: false, error: 'body must be a JSON object' });
      return true;
    }
    const hasNestedConfig = isPlainObject(body.config);
    const cleaned = { ...(hasNestedConfig ? body.config : body) };
    if (!hasNestedConfig) {
      delete cleaned.updatedBy;
      delete cleaned.summary;
    }
    const isFull = req.method === 'PUT';
    const checked = validateConfigPatch(cleaned, { full: isFull });
    if (checked.error) {
      sendJSON(res, 400, { ok: false, error: checked.error });
      return true;
    }
    const updatedBy = extractUpdatedBy(body);
    const summary = extractUpdateSummary(body, isFull);

    const nextState = await storage.withProfileLock(profileId, async () => {
      const state = storage.loadState(profileId);
      const next = mergeNextConfig(state, checked.value, profileId, isFull);
      const updatedState = {
        configVersion: state.configVersion + 1,
        updatedBy,
        updatedAt: next.updatedAt,
        summary,
        config: next,
        history: [createSnapshot(state), ...(state.history || [])].slice(0, MAX_HISTORY),
      };
      await storage.saveState(profileId, updatedState);
      return updatedState;
    });
    sendJSON(res, 200, buildConfigResponse(profileId, nextState), {
      ETag: `"v${nextState.configVersion}"`,
    });
    return true;
  }

  function handleGetHistory(_req, res, _url, profileId) {
    const state = storage.loadState(profileId);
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

  async function handleRollbackConfig(req, res, _url, profileId) {
    const parsed = await readBodyOrReply(req, res);
    if (!parsed.ok) return true;
    const { body } = parsed;
    const rollbackRes = await storage.withProfileLock(profileId, async () => {
      const state = storage.loadState(profileId);
      const history = state.history || [];
      const resolved = resolveRollbackTarget(history, body.targetVersion);
      if (resolved.errorStatus) return resolved;

      const now = new Date().toISOString();
      const restored = structuredClone(resolved.target.config);
      restored.updatedAt = now;
      const updatedState = {
        configVersion: state.configVersion + 1,
        updatedBy: extractUpdatedBy(body),
        updatedAt: now,
        summary: `回滚到版本 v${resolved.target.version}`,
        config: restored,
        history: [createSnapshot(state), ...history].slice(0, MAX_HISTORY),
      };
      await storage.saveState(profileId, updatedState);
      return { nextState: updatedState, targetVersion: resolved.target.version };
    });
    if (rollbackRes.errorStatus) {
      sendJSON(res, rollbackRes.errorStatus, { ok: false, error: rollbackRes.error });
      return true;
    }
    const { nextState, targetVersion: rolledBackTo } = rollbackRes;
    sendJSON(res, 200, buildConfigResponse(profileId, nextState, { extra: { rolledBackTo } }), {
      ETag: `"v${nextState.configVersion}"`,
    });
    return true;
  }

  const CONFIG_ROUTES = {
    'GET /api/luna-config': handleGetConfig,
    'PATCH /api/luna-config': handleUpdateConfig,
    'PUT /api/luna-config': handleUpdateConfig,
    'GET /api/luna-config/history': handleGetHistory,
    'POST /api/luna-config/rollback': handleRollbackConfig,
  };

  function dispatchProtectedConfig(req, res, url, profileId) {
    const auth = authorize(req, profileId);
    if (!auth.ok) {
      sendJSON(res, auth.status, { ok: false, error: auth.error });
      return true;
    }
    const routeKey = `${req.method} ${url.pathname}`;
    const handler = Object.hasOwn(CONFIG_ROUTES, routeKey) ? CONFIG_ROUTES[routeKey] : null;
    if (!handler) {
      sendJSON(res, 404, { ok: false, error: 'not found' });
      return true;
    }
    return handler(req, res, url, profileId);
  }

  return async function handleConfigRequest(req, res) {
    const url = parseRequestUrl(req.url);
    if (!url) return false;
    const { pathname } = url;
    if (!pathname.startsWith('/api/luna-config') && pathname !== '/api/luna-announcements') {
      return false;
    }
    const profileId = url.searchParams.get('profile') || 'default';
    if (!isValidProfileId(profileId)) {
      sendJSON(res, 400, { ok: false, error: 'invalid profile id' });
      return true;
    }
    if (pathname === '/api/luna-announcements') {
      return handleAnnouncements(req, res, profileId);
    }
    return dispatchProtectedConfig(req, res, url, profileId);
  };
}
