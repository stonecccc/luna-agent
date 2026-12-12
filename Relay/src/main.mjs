import { createRelay } from './server.mjs';

async function main() {
  const port = Number(process.env.PI_LINK_PORT ?? 18106);
  const host = process.env.PI_LINK_HOST?.trim() || '127.0.0.1';
  const proxy = process.env.PI_LINK_PROXY_MODE ?? '0';
  if (!Number.isInteger(port) || port < 1 || port > 65535 || !['0', '1'].includes(proxy))
    throw new Error('configuration');
  const budgets = JSON.parse(process.env.PI_LINK_BUDGETS ?? '{}');
  const configDir = process.env.PI_LINK_CONFIG_DIR?.trim() || null;
  let configTokens = null;
  if (process.env.PI_LINK_CONFIG_TOKENS?.trim()) {
    configTokens = JSON.parse(process.env.PI_LINK_CONFIG_TOKENS);
  } else if (process.env.PI_LINK_CONFIG_TOKEN?.trim()) {
    configTokens = { '*': process.env.PI_LINK_CONFIG_TOKEN.trim() };
  }
  const configApi = configDir || configTokens ? { dataDir: configDir, tokens: configTokens } : null;
  const relay = createRelay({ proxyMode: proxy === '1', budgets, configApi });
  await relay.listen(port, host);
  let stopping = false;
  const stop = async () => {
    if (stopping) return;
    stopping = true;
    try {
      await relay.close();
    } catch {
      process.exitCode = 1;
    }
  };
  process.once('SIGINT', stop);
  process.once('SIGTERM', stop);
}

// Static failure only. No URLs, IPs, room values, close reasons or bodies go to logs.
main().catch(() => {
  console.error('Pi Link Relay failed to start');
  process.exitCode = 1;
});
