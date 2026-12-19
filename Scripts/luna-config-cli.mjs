#!/usr/bin/env node
/**
 * Luna Agent 远程配置与公告 CLI（供 AI 助手或用户命令行调用）
 *
 * 环境变量：
 *   LUNA_CONFIG_API_URL   远程配置服务根地址（如 https://relay.example.com）
 *   LUNA_CONFIG_API_TOKEN 独立 Bearer Token
 *   LUNA_CONFIG_PROFILE   默认 profileId（默认 default）
 *   LUNA_CONFIG_ACTOR     操作者标识（默认 ai:assistant）
 *
 * 用法示例：
 *   node Scripts/luna-config-cli.mjs get
 *   node Scripts/luna-config-cli.mjs patch --summary "更新公告板地址" --json '{"api":{"groupBoardURL":"https://board.example.com"}}'
 *   node Scripts/luna-config-cli.mjs put --file ./luna.env.json --summary "全量同步环境文件"
 *   node Scripts/luna-config-cli.mjs history
 *   node Scripts/luna-config-cli.mjs rollback [--version 1]
 *   node Scripts/luna-config-cli.mjs announce --id ann-1.2.0 --version 1.2.0 --title "新版本上线" --highlight "支持远程调配置" --highlight "新增新手引导"
 */
import fs from 'node:fs';

const VALUE_FLAG_MAP = {
  '--url': 'url',
  '--token': 'token',
  '--profile': 'profile',
  '--by': 'by',
  '--summary': 'summary',
  '--json': 'json',
  '--file': 'file',
  '--version': 'version',
  '--build': 'build',
  '--id': 'id',
  '--title': 'title',
  '--hint': 'hint',
};

function parseArgs(argv) {
  const [cmd, ...rest] = argv;
  const opts = { highlights: [] };
  for (let i = 0; i < rest.length; i += 1) {
    const a = rest[i];
    if (Object.hasOwn(VALUE_FLAG_MAP, a)) {
      opts[VALUE_FLAG_MAP[a]] = rest[++i];
    } else if (a === '--highlight') {
      opts.highlights.push(rest[++i]);
    } else if (a === '--include-secrets') {
      opts.includeSecrets = true;
    }
  }
  return { cmd, opts };
}

function usage() {
  console.error(
    [
      'Usage: luna-config-cli.mjs <get|patch|put|history|rollback|announce|announcements> [options]',
      'Options: --url <baseURL> --token <bearer> --profile <id> --by <actor> --summary <text>',
      '         --json <json> | --file <path> | --version <n|ver> | --id <id> --title <t> --highlight <h>',
    ].join('\n'),
  );
  process.exit(2);
}

function failWithUsageError(message) {
  console.error(message);
  process.exit(2);
}

function buildWriteConfigRequest(cmd, ctx) {
  const raw = ctx.opts.file ? fs.readFileSync(ctx.opts.file, 'utf8') : ctx.opts.json;
  if (!raw) failWithUsageError('Provide --json or --file');
  return {
    endpoint: `${ctx.baseURL}/api/luna-config?profile=${ctx.encodedProfile}`,
    method: cmd.toUpperCase(),
    body: JSON.stringify({
      updatedBy: ctx.actor,
      summary: ctx.opts.summary || '',
      config: JSON.parse(raw),
    }),
  };
}

function buildAnnounceRequest(ctx) {
  if (!ctx.opts.title || ctx.opts.highlights.length === 0) {
    failWithUsageError('announce requires --title and at least one --highlight');
  }
  return {
    endpoint: `${ctx.baseURL}/api/luna-announcements?profile=${ctx.encodedProfile}`,
    method: 'POST',
    body: JSON.stringify({
      id: ctx.opts.id || `ann-${Date.now()}`,
      version: ctx.opts.version || '',
      build: ctx.opts.build || '',
      title: ctx.opts.title,
      highlights: ctx.opts.highlights,
      actionHint: ctx.opts.hint || '',
    }),
  };
}

const REQUEST_BUILDERS = {
  get: (ctx) => ({
    endpoint: `${ctx.baseURL}/api/luna-config?profile=${ctx.encodedProfile}${ctx.opts.includeSecrets ? '&includeSecrets=1' : ''}`,
    method: 'GET',
  }),
  patch: (ctx) => buildWriteConfigRequest('patch', ctx),
  put: (ctx) => buildWriteConfigRequest('put', ctx),
  history: (ctx) => ({
    endpoint: `${ctx.baseURL}/api/luna-config/history?profile=${ctx.encodedProfile}`,
    method: 'GET',
  }),
  rollback: (ctx) => {
    const payload = { updatedBy: ctx.actor };
    if (ctx.opts.version !== undefined) payload.targetVersion = Number(ctx.opts.version);
    return {
      endpoint: `${ctx.baseURL}/api/luna-config/rollback?profile=${ctx.encodedProfile}`,
      method: 'POST',
      body: JSON.stringify(payload),
    };
  },
  announcements: (ctx) => ({
    endpoint: `${ctx.baseURL}/api/luna-announcements`,
    method: 'GET',
  }),
  announce: buildAnnounceRequest,
};

async function main() {
  const { cmd, opts } = parseArgs(process.argv.slice(2));
  if (!cmd || ['-h', '--help'].includes(cmd) || !Object.hasOwn(REQUEST_BUILDERS, cmd)) {
    usage();
  }

  const baseURL = (opts.url || process.env.LUNA_CONFIG_API_URL || '').replace(/\/+$/, '');
  const token = (opts.token || process.env.LUNA_CONFIG_API_TOKEN || '').trim();
  const profile = (opts.profile || process.env.LUNA_CONFIG_PROFILE || 'default').trim();
  const actor = (opts.by || process.env.LUNA_CONFIG_ACTOR || 'ai:assistant').trim();

  if (!baseURL) failWithUsageError('Missing --url or LUNA_CONFIG_API_URL');
  if (cmd !== 'announcements' && !token) {
    failWithUsageError('Missing --token or LUNA_CONFIG_API_TOKEN');
  }

  const headers = { 'Content-Type': 'application/json' };
  if (token) headers.Authorization = `Bearer ${token}`;

  const reqSpec = REQUEST_BUILDERS[cmd]({
    baseURL,
    actor,
    opts,
    encodedProfile: encodeURIComponent(profile),
  });
  const res = await fetch(reqSpec.endpoint, {
    method: reqSpec.method,
    headers,
    body: reqSpec.body,
  });
  const text = await res.text();
  if (!res.ok) {
    console.error(`HTTP ${res.status}: ${text}`);
    process.exit(1);
  }
  console.log(text);
}

main().catch((err) => {
  console.error(err.message || String(err));
  process.exit(1);
});
