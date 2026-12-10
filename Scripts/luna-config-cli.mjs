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

function parseArgs(argv) {
  const [cmd, ...rest] = argv;
  const opts = { highlights: [] };
  for (let i = 0; i < rest.length; i += 1) {
    const a = rest[i];
    if (a === '--url') opts.url = rest[++i];
    else if (a === '--token') opts.token = rest[++i];
    else if (a === '--profile') opts.profile = rest[++i];
    else if (a === '--by') opts.by = rest[++i];
    else if (a === '--summary') opts.summary = rest[++i];
    else if (a === '--json') opts.json = rest[++i];
    else if (a === '--file') opts.file = rest[++i];
    else if (a === '--version') opts.version = rest[++i];
    else if (a === '--build') opts.build = rest[++i];
    else if (a === '--id') opts.id = rest[++i];
    else if (a === '--title') opts.title = rest[++i];
    else if (a === '--hint') opts.hint = rest[++i];
    else if (a === '--highlight') opts.highlights.push(rest[++i]);
    else if (a === '--include-secrets') opts.includeSecrets = true;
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

async function main() {
  const { cmd, opts } = parseArgs(process.argv.slice(2));
  if (!cmd || ['-h', '--help'].includes(cmd)) usage();

  const baseURL = (opts.url || process.env.LUNA_CONFIG_API_URL || '').replace(/\/+$/, '');
  const token = (opts.token || process.env.LUNA_CONFIG_API_TOKEN || '').trim();
  const profile = (opts.profile || process.env.LUNA_CONFIG_PROFILE || 'default').trim();
  const actor = (opts.by || process.env.LUNA_CONFIG_ACTOR || 'ai:assistant').trim();

  if (!baseURL) {
    console.error('Missing --url or LUNA_CONFIG_API_URL');
    process.exit(2);
  }
  if (cmd !== 'announcements' && !token) {
    console.error('Missing --token or LUNA_CONFIG_API_TOKEN');
    process.exit(2);
  }

  const headers = { 'Content-Type': 'application/json' };
  if (token) headers.Authorization = `Bearer ${token}`;

  let endpoint = '';
  let method = 'GET';
  let body;

  if (cmd === 'get') {
    const sec = opts.includeSecrets ? '&includeSecrets=1' : '';
    endpoint = `${baseURL}/api/luna-config?profile=${encodeURIComponent(profile)}${sec}`;
  } else if (cmd === 'patch' || cmd === 'put') {
    const raw = opts.file ? fs.readFileSync(opts.file, 'utf8') : opts.json;
    if (!raw) {
      console.error('Provide --json or --file');
      process.exit(2);
    }
    const config = JSON.parse(raw);
    endpoint = `${baseURL}/api/luna-config?profile=${encodeURIComponent(profile)}`;
    method = cmd.toUpperCase();
    body = JSON.stringify({ updatedBy: actor, summary: opts.summary || '', config });
  } else if (cmd === 'history') {
    endpoint = `${baseURL}/api/luna-config/history?profile=${encodeURIComponent(profile)}`;
  } else if (cmd === 'rollback') {
    endpoint = `${baseURL}/api/luna-config/rollback?profile=${encodeURIComponent(profile)}`;
    method = 'POST';
    const payload = { updatedBy: actor };
    if (opts.version !== undefined) payload.targetVersion = Number(opts.version);
    body = JSON.stringify(payload);
  } else if (cmd === 'announcements') {
    endpoint = `${baseURL}/api/luna-announcements`;
  } else if (cmd === 'announce') {
    if (!opts.title || opts.highlights.length === 0) {
      console.error('announce requires --title and at least one --highlight');
      process.exit(2);
    }
    endpoint = `${baseURL}/api/luna-announcements?profile=${encodeURIComponent(profile)}`;
    method = 'POST';
    body = JSON.stringify({
      id: opts.id || `ann-${Date.now()}`,
      version: opts.version || '',
      build: opts.build || '',
      title: opts.title,
      highlights: opts.highlights,
      actionHint: opts.hint || '',
    });
  } else {
    usage();
  }

  const res = await fetch(endpoint, { method, headers, body });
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
