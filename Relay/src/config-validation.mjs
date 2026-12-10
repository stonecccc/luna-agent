import crypto from 'node:crypto';

export const MAX_BODY_BYTES = 256 * 1024;
export const MAX_HISTORY = 30;
export const MAX_ANNOUNCEMENTS = 50;

const API_KEYS = new Set([
  'multicaServerURL',
  'multicaWorkspaceId',
  'multicaWorkspaceName',
  'multicaToken',
  'groupBoardURL',
  'groupBoardToken',
  'relayWebSocketURL',
  'relayBaseURL',
  'relayAPIKey',
  'relayAPIFormat',
  'remoteConfigURL',
  'remoteConfigToken',
  'announcementURL',
  'mausBotURL',
  'mausBotToken',
]);

const SECRET_API_KEYS = new Set([
  'multicaToken',
  'groupBoardToken',
  'remoteConfigToken',
  'mausBotToken',
  'relayAPIKey',
]);

const PATH_KEYS = new Set([
  'vaultRoot',
  'healthArchiveTool',
  'healthArchiveDir',
  'workbenchFile',
  'recordsFile',
]);

const OFFICE_KEYS = new Set([
  'id',
  'name',
  'deviceLabel',
  'workspaceId',
  'appearanceRaw',
  'isEnabled',
  'note',
]);

const EMPLOYEE_KEYS = new Set([
  'id',
  'officeId',
  'name',
  'roleRaw',
  'providerSlug',
  'modelId',
  'isEnabled',
  'note',
]);

const ROOT_KEYS = new Set([
  'schemaVersion',
  'profileId',
  'profileName',
  'userNickname',
  'appDisplayName',
  'updatedAt',
  'api',
  'offices',
  'employees',
  'customPaths',
  'agentCatalog',
]);

export function isPlainObject(v) {
  return Boolean(v) && typeof v === 'object' && !Array.isArray(v);
}

export function isValidProfileId(id) {
  return typeof id === 'string' && /^[a-zA-Z0-9_-]{1,48}$/.test(id);
}

export function defaultConfig(profileId) {
  return {
    schemaVersion: 2,
    profileId,
    profileName: '默认环境',
    userNickname: '',
    appDisplayName: 'Luna Agent',
    updatedAt: new Date().toISOString(),
    api: {
      multicaServerURL: '',
      multicaWorkspaceId: '',
      multicaWorkspaceName: '',
      multicaToken: '',
      groupBoardURL: '',
      groupBoardToken: '',
      relayWebSocketURL: '',
      relayBaseURL: '',
      remoteConfigURL: '',
      remoteConfigToken: '',
      announcementURL: '',
    },
    offices: [],
    employees: [],
    customPaths: {
      vaultRoot: '',
      healthArchiveTool: '',
      healthArchiveDir: '',
      workbenchFile: '',
      recordsFile: '',
    },
  };
}

export function validateURL(key, val) {
  if (val === '') return null;
  if (typeof val !== 'string' || val.length > 512) return `invalid ${key}`;
  const isWS = key === 'relayWebSocketURL';
  if (isWS && !/^(wss?:\/\/)/i.test(val)) return `${key} must start with ws:// or wss://`;
  if (!isWS && !/^(https?:\/\/)/i.test(val)) return `${key} must start with http:// or https://`;
  try {
    new URL(val);
  } catch {
    return `invalid ${key}`;
  }
  return null;
}

export function validateConfigPatch(input, { full = false } = {}) {
  if (!isPlainObject(input)) return { error: 'config must be a JSON object' };
  const out = {};
  for (const [k, v] of Object.entries(input)) {
    if (!ROOT_KEYS.has(k)) return { error: `unknown field: ${k}` };
    if (k === 'schemaVersion') {
      if (!Number.isInteger(v) || v < 1 || v > 10) return { error: 'invalid schemaVersion' };
      out.schemaVersion = v;
    } else if (
      ['profileId', 'profileName', 'userNickname', 'appDisplayName', 'updatedAt'].includes(k)
    ) {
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
        if (typeof pv !== 'string' || pv.length > 512)
          return { error: `invalid customPaths.${pk}` };
        pOut[pk] = pv.trim();
      }
      out.customPaths = pOut;
    } else if (k === 'offices') {
      if (!Array.isArray(v) || v.length > 64) return { error: 'offices must be an array (max 64)' };
      const list = [];
      for (const item of v) {
        if (!isPlainObject(item)) return { error: 'each office must be an object' };
        const o = {
          id: '',
          name: '',
          deviceLabel: '',
          workspaceId: '',
          appearanceRaw: 'studio',
          isEnabled: true,
          note: '',
        };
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
      const customAgents = Array.isArray(v.customAgents)
        ? v.customAgents
            .slice(0, 64)
            .filter(isPlainObject)
            .map((a) => ({
              id: String(a.id || '')
                .trim()
                .slice(0, 80),
              displayName: String(a.displayName || '')
                .trim()
                .slice(0, 120),
              cliPath: String(a.cliPath || '')
                .trim()
                .slice(0, 256),
              defaultModel: String(a.defaultModel || '')
                .trim()
                .slice(0, 160),
              customModels: Array.isArray(a.customModels)
                ? a.customModels
                    .slice(0, 64)
                    .map((m) => String(m || '').trim())
                    .filter(Boolean)
                : [],
              isEnabled: typeof a.isEnabled === 'boolean' ? a.isEnabled : true,
            }))
            .filter((a) => a.id)
        : [];
      const customModelsByInstance = {};
      if (isPlainObject(v.customModelsByInstance)) {
        for (const [instId, models] of Object.entries(v.customModelsByInstance)) {
          if (Array.isArray(models)) {
            customModelsByInstance[String(instId).slice(0, 80)] = models
              .slice(0, 64)
              .map((m) => String(m || '').trim())
              .filter(Boolean);
          }
        }
      }
      out.agentCatalog = {
        customAgents,
        customModelsByInstance,
        updatedAt:
          typeof v.updatedAt === 'string' ? v.updatedAt.slice(0, 64) : new Date().toISOString(),
      };
    } else if (k === 'employees') {
      if (!Array.isArray(v) || v.length > 128)
        return { error: 'employees must be an array (max 128)' };
      const list = [];
      for (const item of v) {
        if (!isPlainObject(item)) return { error: 'each employee must be an object' };
        const e = {
          id: '',
          officeId: '',
          name: '',
          roleRaw: 'sub',
          providerSlug: 'codex',
          modelId: '',
          isEnabled: true,
          note: '',
        };
        for (const [ek, ev] of Object.entries(item)) {
          if (!EMPLOYEE_KEYS.has(ek)) return { error: `unknown employee field: ${ek}` };
          if (ek === 'isEnabled') {
            if (typeof ev !== 'boolean') return { error: 'employee.isEnabled must be boolean' };
            e.isEnabled = ev;
          } else {
            if (typeof ev !== 'string' || ev.length > 256)
              return { error: `invalid employee.${ek}` };
            e[ek] = ev.trim();
          }
        }
        if (!e.id || !e.officeId || !e.name)
          return { error: 'employee requires id, officeId and name' };
        list.push(e);
      }
      out.employees = list;
    }
  }
  if (full && !out.api) out.api = {};
  return { value: out };
}

export function redactConfig(cfg) {
  const copy = structuredClone(cfg);
  if (copy.api) {
    for (const k of SECRET_API_KEYS) {
      if (copy.api[k]) copy.api[k] = '***';
    }
  }
  return copy;
}

export function safeEqual(a, b) {
  const ab = Buffer.from(String(a), 'utf8');
  const bb = Buffer.from(String(b), 'utf8');
  if (ab.length !== bb.length || ab.length === 0) return false;
  return crypto.timingSafeEqual(ab, bb);
}

export function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', (chunk) => {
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
      try {
        resolve(JSON.parse(raw));
      } catch {
        reject(Object.assign(new Error('invalid JSON'), { status: 400 }));
      }
    });
    req.on('error', () => reject(Object.assign(new Error('read error'), { status: 400 })));
  });
}

export function sendJSON(res, status, payload, extraHeaders = {}) {
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    ...extraHeaders,
  });
  res.end(payload === null ? '' : JSON.stringify(payload));
}
