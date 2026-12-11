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

const OFFICE_SPEC = {
  singular: 'office',
  plural: 'offices',
  maxItems: 64,
  keys: new Set(['id', 'name', 'deviceLabel', 'workspaceId', 'appearanceRaw', 'isEnabled', 'note']),
  defaults: () => ({
    id: '',
    name: '',
    deviceLabel: '',
    workspaceId: '',
    appearanceRaw: 'studio',
    isEnabled: true,
    note: '',
  }),
  requiredFields: ['id', 'name'],
  requiredError: 'office requires id and name',
};

const EMPLOYEE_SPEC = {
  singular: 'employee',
  plural: 'employees',
  maxItems: 128,
  keys: new Set([
    'id',
    'officeId',
    'name',
    'roleRaw',
    'providerSlug',
    'modelId',
    'isEnabled',
    'note',
  ]),
  defaults: () => ({
    id: '',
    officeId: '',
    name: '',
    roleRaw: 'sub',
    providerSlug: 'codex',
    modelId: '',
    isEnabled: true,
    note: '',
  }),
  requiredFields: ['id', 'officeId', 'name'],
  requiredError: 'employee requires id, officeId and name',
};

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

function validateSchemaVersion(v) {
  if (!Number.isInteger(v) || v < 1 || v > 10) return { error: 'invalid schemaVersion' };
  return { value: v };
}

function validateRootString(key, v) {
  if (typeof v !== 'string' || v.length > 128) return { error: `invalid ${key}` };
  if (key === 'profileId' && !isValidProfileId(v)) return { error: 'invalid profileId' };
  return { value: v.trim() };
}

function validateApiSection(v) {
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
  return { value: apiOut };
}

function validateCustomPaths(v) {
  if (!isPlainObject(v)) return { error: 'customPaths must be an object' };
  const pOut = {};
  for (const [pk, pv] of Object.entries(v)) {
    if (!PATH_KEYS.has(pk)) return { error: `unknown customPaths field: ${pk}` };
    if (typeof pv !== 'string' || pv.length > 512) return { error: `invalid customPaths.${pk}` };
    pOut[pk] = pv.trim();
  }
  return { value: pOut };
}

function assignEntityField(entry, field, val, spec) {
  if (!spec.keys.has(field)) return `unknown ${spec.singular} field: ${field}`;
  if (field === 'isEnabled') {
    if (typeof val !== 'boolean') return `${spec.singular}.isEnabled must be boolean`;
    entry.isEnabled = val;
    return null;
  }
  if (typeof val !== 'string' || val.length > 256) return `invalid ${spec.singular}.${field}`;
  entry[field] = val.trim();
  return null;
}

function validateEntityItem(item, spec) {
  if (!isPlainObject(item)) return { error: `each ${spec.singular} must be an object` };
  const entry = spec.defaults();
  for (const [field, val] of Object.entries(item)) {
    const fieldErr = assignEntityField(entry, field, val, spec);
    if (fieldErr) return { error: fieldErr };
  }
  for (const reqField of spec.requiredFields) {
    if (!entry[reqField]) return { error: spec.requiredError };
  }
  return { value: entry };
}

function validateEntityList(v, spec) {
  if (!Array.isArray(v) || v.length > spec.maxItems) {
    return { error: `${spec.plural} must be an array (max ${spec.maxItems})` };
  }
  const list = [];
  for (const item of v) {
    const res = validateEntityItem(item, spec);
    if (res.error) return res;
    list.push(res.value);
  }
  return { value: list };
}

function sanitizeStringArray(arr, maxLen) {
  if (!Array.isArray(arr)) return [];
  return arr
    .slice(0, maxLen)
    .map((m) => String(m || '').trim())
    .filter(Boolean);
}

function sanitizeCustomAgent(a) {
  return {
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
    customModels: sanitizeStringArray(a.customModels, 64),
    isEnabled: typeof a.isEnabled === 'boolean' ? a.isEnabled : true,
  };
}

function validateAgentCatalog(v) {
  if (!isPlainObject(v)) return { error: 'agentCatalog must be an object' };
  const customAgents = Array.isArray(v.customAgents)
    ? v.customAgents
        .slice(0, 64)
        .filter(isPlainObject)
        .map(sanitizeCustomAgent)
        .filter((a) => a.id)
    : [];
  const customModelsByInstance = {};
  if (isPlainObject(v.customModelsByInstance)) {
    for (const [instId, models] of Object.entries(v.customModelsByInstance)) {
      if (Array.isArray(models)) {
        customModelsByInstance[String(instId).slice(0, 80)] = sanitizeStringArray(models, 64);
      }
    }
  }
  const updatedAt =
    typeof v.updatedAt === 'string' ? v.updatedAt.slice(0, 64) : new Date().toISOString();
  return { value: { customAgents, customModelsByInstance, updatedAt } };
}

const UI_CONFIG_SECTIONS = new Set([
  'board',
  'assistant',
  'prompts',
  'quickPresets',
  'models',
  'chat',
  'titleSanitizer',
  'textRules',
  'workbench',
  'branding',
]);

function validateUiConfig(v) {
  if (v === null) return { value: null };
  if (!isPlainObject(v)) return { error: 'uiConfig must be an object or null' };
  if (JSON.stringify(v).length > 128 * 1024) return { error: 'uiConfig payload too large' };
  const out = {};
  for (const [rawKey, secVal] of Object.entries(v)) {
    const key = rawKey === 'whiteboard' ? 'board' : rawKey;
    if (!UI_CONFIG_SECTIONS.has(key)) return { error: `unknown uiConfig section: ${rawKey}` };
    if (!isPlainObject(secVal)) return { error: `uiConfig.${key} must be an object` };
    out[key] =
      key === 'board' && isPlainObject(out.board)
        ? { ...secVal, ...out.board }
        : structuredClone(secVal);
  }
  return { value: out };
}

const ROOT_VALIDATORS = {
  schemaVersion: (v) => validateSchemaVersion(v),
  profileId: (v) => validateRootString('profileId', v),
  profileName: (v) => validateRootString('profileName', v),
  userNickname: (v) => validateRootString('userNickname', v),
  appDisplayName: (v) => validateRootString('appDisplayName', v),
  updatedAt: (v) => validateRootString('updatedAt', v),
  api: validateApiSection,
  customPaths: validateCustomPaths,
  offices: (v) => validateEntityList(v, OFFICE_SPEC),
  employees: (v) => validateEntityList(v, EMPLOYEE_SPEC),
  agentCatalog: validateAgentCatalog,
  uiConfig: validateUiConfig,
};

export function validateConfigPatch(input, { full = false } = {}) {
  if (!isPlainObject(input)) return { error: 'config must be a JSON object' };
  const out = {};
  for (const [k, v] of Object.entries(input)) {
    const validator = Object.hasOwn(ROOT_VALIDATORS, k) ? ROOT_VALIDATORS[k] : null;
    if (!validator) return { error: `unknown field: ${k}` };
    const checked = validator(v);
    if (checked.error) return checked;
    out[k] = checked.value;
  }
  if (full && !out.api) out.api = {};
  return { value: out };
}

function trimmedStringOr(val, fallback = '') {
  return typeof val === 'string' && val.trim() ? val.trim() : fallback;
}

export function validateAnnouncement(body) {
  if (!isPlainObject(body)) return { error: 'announcement must be a JSON object' };
  const id = trimmedStringOr(body.id, `ann-${Date.now()}`);
  const version = trimmedStringOr(body.version);
  const build = trimmedStringOr(body.build);
  const title = trimmedStringOr(body.title);
  const publishedAt = trimmedStringOr(body.publishedAt, new Date().toISOString());
  const actionHint = trimmedStringOr(body.actionHint);
  const highlights = Array.isArray(body.highlights)
    ? body.highlights
        .filter((x) => typeof x === 'string' && x.trim())
        .map((x) => x.trim())
        .slice(0, 12)
    : [];
  if (!title || highlights.length === 0) {
    return { error: 'title and non-empty highlights are required' };
  }
  return { value: { id, version, build, title, publishedAt, highlights, actionHint } };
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
