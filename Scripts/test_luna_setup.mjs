#!/usr/bin/env node

/**
 * Luna Agent P0 电脑端一键安装、luna-pair-v3 配对与 Schema v4 自动化单测
 * 运行方式：node --test Scripts/test_luna_setup.mjs
 */

import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import { encodeQRMatrix, renderQRSvg, renderQRTerminal } from './luna-qr-terminal.mjs';
import {
  buildLunaPairV3Payload,
  buildMicroPageHTML,
  checkMacSleepPolicy,
  checkModelsReady,
  collectReachableEndpoints,
  createPairingMicroServer,
  decodeLunaPairV3URI,
  encodeLunaPairV3URI,
  guideFirstModelSetup,
  isAllowedMicroPageHost,
  isAllowedMicroPageOrigin,
  isLoopbackOrInvalidHost,
  mintPairingCode,
  normalizeEndpointURL,
  parseCLIArgs,
  probeLocalEngine,
  redactSecrets,
  runDoctorChecks,
} from './luna-setup.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..');

test('QR 编码器：支持短文本与长 luna-pair-v3 链接，且 Finder/Timing/DarkModule 符合 ISO/IEC 18004', () => {
  const shortQR = encodeQRMatrix('luna-agent://pair?v=3&d=test', 'M');
  assert.ok(shortQR.version >= 1 && shortQR.version <= 20);
  assert.equal(shortQR.size, shortQR.version * 4 + 17);

  // 校验左上角 7x7 Finder Pattern 边框为暗模块、内框为亮模块、3x3 中心为暗模块
  for (let i = 0; i < 7; i += 1) {
    assert.equal(shortQR.modules[0][i], true);
    assert.equal(shortQR.modules[6][i], true);
    assert.equal(shortQR.modules[i][0], true);
    assert.equal(shortQR.modules[i][6], true);
  }
  assert.equal(shortQR.modules[3][3], true);
  assert.equal(shortQR.modules[1][1], false);
  // Dark module 固定位于 (8, size - 8)
  assert.equal(shortQR.modules[shortQR.size - 8][8], true);

  // 模拟真实 450+ 字节 luna-pair-v3 链接
  const longText = `luna-agent://pair?v=3&d=${'A'.repeat(480)}`;
  const longQR = encodeQRMatrix(longText, 'M');
  assert.ok(longQR.version >= 10);

  const svg = renderQRSvg(longText, { sizePx: 248 });
  assert.ok(svg.startsWith('<svg ') && svg.endsWith('</svg>'));
  assert.ok(svg.includes('fill="#FFFFFF"'));

  const term = renderQRTerminal(shortQR ? 'luna-agent://pair?v=3&d=abc' : '', { ansi: false });
  assert.ok(term.split('\n').length > 10);
  assert.ok(/[█▀▄ ]/.test(term));
});

test('回环与非法地址硬过滤：严禁 127.0.0.1 / localhost / 公网明文 HTTP 入码', () => {
  assert.equal(isLoopbackOrInvalidHost('127.0.0.1'), true);
  assert.equal(isLoopbackOrInvalidHost('localhost'), true);
  assert.equal(isLoopbackOrInvalidHost('::1'), true);
  assert.equal(isLoopbackOrInvalidHost('0.0.0.0'), true);
  assert.equal(isLoopbackOrInvalidHost('169.254.12.34'), true);
  assert.equal(isLoopbackOrInvalidHost('10.0.0.42'), false);
  assert.equal(isLoopbackOrInvalidHost('my-mac.local'), false);

  // 回环地址全部拒绝
  assert.equal(normalizeEndpointURL('http://127.0.0.1:8799', 'lan'), null);
  assert.equal(normalizeEndpointURL('http://localhost:8799', 'lan'), null);
  // 局域网允许 RFC1918 HTTP 与 .local HTTP
  assert.equal(normalizeEndpointURL('http://10.0.0.42:8799', 'lan'), 'http://10.0.0.42:8799');
  assert.equal(
    normalizeEndpointURL('http://my-mac.local:8799', 'bonjour'),
    'http://my-mac.local:8799',
  );
  // 公网 / Tailscale / Tunnel 强制 HTTPS
  assert.equal(normalizeEndpointURL('http://my-mac.tailnet.ts.net', 'tailnet'), null);
  assert.equal(
    normalizeEndpointURL('https://my-mac.tailnet.ts.net', 'tailnet'),
    'https://my-mac.tailnet.ts.net',
  );
  assert.equal(normalizeEndpointURL('http://c-demo.example.com', 'tunnel'), null);
  assert.equal(
    normalizeEndpointURL('https://c-demo.example.com', 'tunnel'),
    'https://c-demo.example.com',
  );
});

test('端点自动采集排序：en0 局域网优先 → Bonjour → Tailscale → Tunnel，零回环地址', () => {
  const endpoints = collectReachableEndpoints({
    port: 8799,
    hostname: 'Studio-Mac.local',
    tailscaleDnsName: 'studio-mac.tailnet.ts.net.',
    publicUrl: 'https://c-demo.luna-agent.example',
    networkInterfaces: {
      lo0: [{ address: '127.0.0.1', family: 'IPv4', internal: true }],
      en1: [{ address: '172.16.8.21', family: 'IPv4', internal: false }],
      en0: [{ address: '10.0.0.42', family: 'IPv4', internal: false }],
    },
  });

  assert.equal(endpoints.length, 5);
  assert.deepEqual(
    endpoints.map((e) => [e.kind, e.url]),
    [
      ['lan', 'http://10.0.0.42:8799'],
      ['lan', 'http://172.16.8.21:8799'],
      ['bonjour', 'http://studio-mac.local:8799'],
      ['tailnet', 'https://studio-mac.tailnet.ts.net'],
      ['tunnel', 'https://c-demo.luna-agent.example'],
    ],
  );
  assert.equal(
    endpoints.some((e) => e.url.includes('127.0.0.1') || e.url.includes('localhost')),
    false,
  );
});

test('luna-pair-v3 载荷编解码与安全拦截', () => {
  const payload = buildLunaPairV3Payload({
    pairCode: 'omb_pair_demo_1234567890abcdef',
    expiresAt: '2026-12-07T05:00:00Z',
    envId: 'env-demo-001',
    host: 'My Mac',
    endpoints: [
      { kind: 'lan', url: 'http://127.0.0.1:8799', p: 1 }, // 必须被自动剔除
      { kind: 'lan', url: 'http://10.0.0.42:8799', p: 10 },
      { kind: 'tunnel', url: 'https://c-demo.luna-agent.example', p: 40 },
    ],
  });

  assert.equal(payload.v, 3);
  assert.equal(payload.type, 'luna-direct-pair');
  assert.equal(payload.endpoints.length, 2);
  assert.equal(payload.endpoints[0].url, 'http://10.0.0.42:8799');

  const uri = encodeLunaPairV3URI(payload);
  assert.ok(uri.startsWith('luna-agent://pair?v=3&d='));

  const decoded = decodeLunaPairV3URI(uri);
  assert.deepEqual(decoded, payload);

  // 若仅有回环地址则必须拒绝签发
  assert.throws(() => {
    buildLunaPairV3Payload({
      pairCode: 'omb_pair_demo_only_loopback',
      expiresAt: Date.now() + 300_000,
      endpoints: [{ kind: 'lan', url: 'http://127.0.0.1:8799', p: 10 }],
    });
  }, /未找到手机可达的网络地址/);
});

test('日志脱敏与微页零技术黑话检查', () => {
  const redacted = redactSecrets(
    'Authorization: Bearer secret-tok-123 credential omb_pair_abcdef123456',
  );
  assert.equal(redacted.includes('secret-tok-123'), false);
  assert.equal(redacted.includes('omb_pair_abcdef123456'), false);

  const html = buildMicroPageHTML({
    hostName: 'My Mac',
    safetyCode: 'A4F2-88C1',
    initialSvg: '<svg></svg>',
    expiresAtMs: Date.now() + 300_000,
    channelSummary: '同 Wi-Fi 局域网直连',
  });
  assert.ok(html.includes('手机扫一扫，3 秒直连'));
  assert.ok(html.includes('A4F2-88C1'));
  assert.ok(html.includes('/api/status'));
  assert.ok(html.includes('/api/refresh'));
  assert.equal(/mausbot|pi-?link/i.test(html), false);
  assert.equal(html.includes('HTTP 401'), false);
});

test('端到端模拟 Luna Agent 本机引擎回环接口：探测、签码、7 项体检与已停用服务保护', async () => {
  const server = http.createServer((req, res) => {
    const url = new URL(req.url || '/', 'http://127.0.0.1');
    const json = (code, data) => {
      res.writeHead(code, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(data));
    };
    if (req.method === 'GET' && url.pathname === '/api/health') return json(200, { ok: true });
    if (req.method === 'GET' && url.pathname === '/.well-known/openmausbot/environment') {
      return json(200, { environmentId: 'env-mock-42', label: 'Demo Mac' });
    }
    if (req.method === 'POST' && url.pathname === '/api/auth/pairing') {
      return json(200, {
        id: 'pair-1',
        code: '123-456',
        credential: 'omb_pair_mock_credential_for_unit_test_only',
        expiresAt: new Date(Date.now() + 300_000).toISOString(),
        serverName: 'Demo Mac',
      });
    }
    if (req.method === 'GET' && url.pathname === '/api/auth/pairing') {
      return json(200, { pairings: [], publicUrl: 'https://c-demo.luna-agent.example' });
    }
    if (req.method === 'GET' && url.pathname === '/api/auth/sessions') {
      return json(200, { sessions: [{ id: 'sess-1', label: 'My iPhone' }] });
    }
    if (req.method === 'GET' && url.pathname === '/api/instances') {
      return json(200, { instances: [{ id: 'default-llm' }] });
    }
    return json(404, { error: 'not found' });
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();

  try {
    const probe = await probeLocalEngine(port);
    assert.equal(probe.running, true);
    assert.equal(probe.environmentId, 'env-mock-42');
    assert.equal(probe.serverName, 'Demo Mac');

    const minted = await mintPairingCode(port);
    assert.equal(minted.code, '123-456');
    assert.ok(minted.credential.startsWith('omb_pair_'));

    const checks = await runDoctorChecks({
      port,
      fix: false,
      nodeVersion: '24.1.0',
      launchAgentsFn: () => [{ name: 'com.openmausbot.daemon.plist', disabled: false }],
      endpointsFn: () => [{ kind: 'lan', url: `http://10.0.0.42:${port}`, p: 10 }],
      tailscaleFn: () => null,
      sleepCheckFn: () => ({
        id: 'sleep',
        status: 'ok',
        title: 'Mac 插电防休眠已开启',
        detail: '',
      }),
    });
    assert.equal(checks.length, 8);
    assert.equal(
      checks.every((c) => c.status === 'ok'),
      true,
    );

    // 验证：若服务未运行且被用户主动停用，doctor --fix 绝不自动拉起
    const stoppedChecks = await runDoctorChecks({
      port: 1,
      fix: true,
      nodeVersion: '24.1.0',
      probeFn: async () => ({ running: false }),
      launchAgentsFn: () => [{ name: 'com.openmausbot.daemon.plist', disabled: true }],
      endpointsFn: () => [{ kind: 'lan', url: 'http://10.0.0.42:8799', p: 10 }],
      tailscaleFn: () => null,
      binaryFn: () => {
        throw new Error('不应尝试拉起已被用户主动停用的服务');
      },
    });
    const engineCheck = stoppedChecks.find((c) => c.id === 'engine');
    assert.equal(engineCheck?.status, 'warn');
    assert.ok(engineCheck?.title.includes('主动停用'));
  } finally {
    server.close();
  }
});

test('CLI 参数解析与 quickstart.sh Schema v4 回归校验', () => {
  const opts = parseCLIArgs(['doctor', '--fix', '--port', '9000', '--no-open']);
  assert.equal(opts.command, 'doctor');
  assert.equal(opts.fix, true);
  assert.equal(opts.port, 9000);
  assert.equal(opts.noOpen, true);

  const quickstart = fs.readFileSync(path.join(REPO_ROOT, 'deploy/selfhost/quickstart.sh'), 'utf8');
  assert.ok(quickstart.includes('"schemaVersion": 4'));
  assert.ok(quickstart.includes('"e2eeRelayURL": relay_ws'));
  assert.ok(quickstart.includes('"relayBaseURL": ""'));
  assert.equal(quickstart.includes('"schemaVersion": 2'), false);
  assert.equal(quickstart.includes('"multicaServerURL"'), false);

  const readme = fs.readFileSync(path.join(REPO_ROOT, 'README.md'), 'utf8');
  assert.ok(readme.includes('install-mac.sh'));
  assert.ok(readme.includes('luna doctor --fix'));
  assert.ok(readme.includes('<details>'));
  assert.ok(readme.includes('无法验证开发者'));
  // 品牌统一门禁：README.md 不得出现 PiLink / pi-link / MausBot / OpenMausBot
  assert.equal(/pi-?link|openmausbot|mausbot/i.test(readme), false);
});

test('AI 模型首配引导与 Mac 防休眠策略检测', async () => {
  // 模型就绪判定
  const readyRes = await checkModelsReady(8799, async () => ({
    ok: true,
    body: { instances: [{ id: 'm1' }, { id: 'm2', disabled: true }] },
  }));
  assert.equal(readyRes.ready, true);
  assert.equal(readyRes.count, 1);

  const emptyRes = await checkModelsReady(8799, async () => ({
    ok: true,
    body: { instances: [] },
  }));
  assert.equal(emptyRes.ready, false);

  // 非交互终端自动不阻塞跳过
  const nonTTY = await guideFirstModelSetup({ interactive: false });
  assert.equal(nonTTY.action, 'skipped-non-tty');

  // 交互选择 1（登录账号）与 3（跳过）
  let calledMode = '';
  const loginRes = await guideFirstModelSetup({
    interactive: true,
    bin: '/usr/local/bin/mock',
    askFn: async () => '1',
    runSetupFn: (_bin, ctx) => {
      calledMode = ctx.mode;
      return true;
    },
  });
  assert.equal(calledMode, 'login');
  assert.equal(loginRes.configured, true);

  const skipRes = await guideFirstModelSetup({
    interactive: true,
    askFn: async () => '3',
  });
  assert.equal(skipRes.action, 'skip');

  // Mac 防休眠策略解析
  const noSleep = checkMacSleepPolicy({
    platform: 'darwin',
    execFn: () => 'Battery Power:\n sleep 10\nAC Power:\n sleep 0\n',
  });
  assert.equal(noSleep.status, 'ok');

  const willSleep = checkMacSleepPolicy({
    platform: 'darwin',
    execFn: () => 'AC Power:\n sleep 15\n',
  });
  assert.equal(willSleep.status, 'warn');
  assert.ok(willSleep.title.includes('15 分钟'));
});

function rawHttpRequest({ port, method = 'GET', pathName = '/', headers = {} }) {
  return new Promise((resolve, reject) => {
    const req = http.request(
      {
        host: '127.0.0.1',
        port,
        method,
        path: pathName,
        headers,
      },
      (res) => {
        let body = '';
        res.setEncoding('utf8');
        res.on('data', (chunk) => {
          body += chunk;
        });
        res.on('end', () => resolve({ statusCode: res.statusCode, body }));
      },
    );
    req.on('error', reject);
    req.end();
  });
}

test('配对微页防 DNS Rebinding：非法 Host 一律 403 拦截，仅放行 127.0.0.1/localhost 当前端口', async () => {
  let refreshCount = 0;
  const mockState = {
    hostName: 'Demo Mac',
    safetyCode: 'A4F2-88C1',
    svg: '<svg>qr</svg>',
    expiresAtMs: Date.now() + 300_000,
    channelSummary: '同 Wi-Fi 局域网直连',
  };
  const server = createPairingMicroServer({
    getState: () => mockState,
    getPairedStatus: () => ({ paired: false, deviceLabel: '' }),
    onRefresh: async () => {
      refreshCount += 1;
      return mockState;
    },
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();

  try {
    assert.equal(isAllowedMicroPageHost(`127.0.0.1:${port}`, port), true);
    assert.equal(isAllowedMicroPageHost(`localhost:${port}`, port), true);
    assert.equal(isAllowedMicroPageHost('evil.example', port), false);
    assert.equal(isAllowedMicroPageHost(`evil.example:${port}`, port), false);

    // 真实 HTTP 请求：非法 Host（DNS Rebinding）访问首页与刷新接口必须返回 403
    const evilGet = await rawHttpRequest({
      port,
      method: 'GET',
      pathName: '/',
      headers: { Host: 'evil.example' },
    });
    assert.equal(evilGet.statusCode, 403);
    assert.equal(evilGet.body.includes('A4F2-88C1'), false);

    const evilPost = await rawHttpRequest({
      port,
      method: 'POST',
      pathName: '/api/refresh',
      headers: { Host: `evil.example:${port}` },
    });
    assert.equal(evilPost.statusCode, 403);
    assert.equal(refreshCount, 0);

    // 合法 Host 放行
    const okLoopback = await rawHttpRequest({
      port,
      method: 'GET',
      pathName: '/',
      headers: { Host: `127.0.0.1:${port}` },
    });
    assert.equal(okLoopback.statusCode, 200);
    assert.ok(okLoopback.body.includes('A4F2-88C1'));

    const okLocalhost = await rawHttpRequest({
      port,
      method: 'GET',
      pathName: '/api/status',
      headers: { Host: `localhost:${port}` },
    });
    assert.equal(okLocalhost.statusCode, 200);
  } finally {
    server.close();
  }
});

test('配对微页防跨源 POST：非法 Origin 返回 403，空 Origin 与本机同源 Origin 正常放行', async () => {
  let refreshCount = 0;
  const mockState = {
    hostName: 'Demo Mac',
    safetyCode: 'B5E3-99D2',
    svg: '<svg>qr2</svg>',
    expiresAtMs: Date.now() + 300_000,
    channelSummary: '同 Wi-Fi 局域网直连',
  };
  const server = createPairingMicroServer({
    getState: () => mockState,
    getPairedStatus: () => ({ paired: false, deviceLabel: '' }),
    onRefresh: async () => {
      refreshCount += 1;
      return mockState;
    },
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();

  try {
    assert.equal(isAllowedMicroPageOrigin(undefined, port), true);
    assert.equal(isAllowedMicroPageOrigin('', port), true);
    assert.equal(isAllowedMicroPageOrigin(`http://127.0.0.1:${port}`, port), true);
    assert.equal(isAllowedMicroPageOrigin(`http://localhost:${port}`, port), true);
    assert.equal(isAllowedMicroPageOrigin('https://evil.example', port), false);
    assert.equal(isAllowedMicroPageOrigin('null', port), false);

    // 真实 HTTP 请求：非法 Origin POST /api/refresh 必须返回 403 且不触发刷新
    const evilOrigin = await rawHttpRequest({
      port,
      method: 'POST',
      pathName: '/api/refresh',
      headers: {
        Host: `127.0.0.1:${port}`,
        Origin: 'https://evil.example',
      },
    });
    assert.equal(evilOrigin.statusCode, 403);
    assert.equal(refreshCount, 0);

    // 沙箱 null Origin 也必须拦截
    const nullOrigin = await rawHttpRequest({
      port,
      method: 'POST',
      pathName: '/api/refresh',
      headers: {
        Host: `127.0.0.1:${port}`,
        Origin: 'null',
      },
    });
    assert.equal(nullOrigin.statusCode, 403);
    assert.equal(refreshCount, 0);

    // 本机同源 Origin 放行
    const sameOrigin = await rawHttpRequest({
      port,
      method: 'POST',
      pathName: '/api/refresh',
      headers: {
        Host: `127.0.0.1:${port}`,
        Origin: `http://127.0.0.1:${port}`,
      },
    });
    assert.equal(sameOrigin.statusCode, 200);
    assert.equal(refreshCount, 1);

    // 无 Origin（本机 curl/CLI）放行
    const emptyOrigin = await rawHttpRequest({
      port,
      method: 'POST',
      pathName: '/api/refresh',
      headers: {
        Host: `localhost:${port}`,
      },
    });
    assert.equal(emptyOrigin.statusCode, 200);
    assert.equal(refreshCount, 2);
  } finally {
    server.close();
  }
});

test('--port 正整数范围校验（1-65535）与 install-mac.sh mktemp 模板末尾 XXXXXX 校验', () => {
  for (const bad of ['0', '65536', '-1', 'abc', '8799.5']) {
    assert.throws(() => parseCLIArgs(['setup', '--port', bad]), /端口号/);
  }
  assert.throws(() => parseCLIArgs(['setup', '--port']), /端口号/);
  assert.equal(parseCLIArgs(['setup', '--port', '1']).port, 1);
  assert.equal(parseCLIArgs(['setup', '--port', '65535']).port, 65535);

  const installSh = fs.readFileSync(path.join(REPO_ROOT, 'Scripts/install-mac.sh'), 'utf8');
  // biome-ignore lint/suspicious/noTemplateCurlyInString: shell parameter expansion literal
  assert.ok(installSh.includes('mktemp "${TMPDIR:-/tmp}/luna-node.tar.gz.XXXXXX"'));
  assert.equal(installSh.includes('XXXXXX.tar.gz'), false);
});

test('install-mac.sh 必须完整安装 luna-setup.mjs 的全部相对模块依赖（防新用户 ERR_MODULE_NOT_FOUND）', () => {
  const installSh = fs.readFileSync(path.join(REPO_ROOT, 'Scripts/install-mac.sh'), 'utf8');
  const requiredFiles = [
    'luna-setup.mjs',
    'luna-setup-html.mjs',
    'luna-qr-terminal.mjs',
    'lib/setup-diagnostics.mjs',
    'lib/setup-network.mjs',
    'lib/setup-pairing.mjs',
  ];
  for (const rel of requiredFiles) {
    assert.ok(installSh.includes(`"${rel}"`), `install-mac.sh 缺少依赖文件声明：${rel}`);
    assert.ok(fs.existsSync(path.join(REPO_ROOT, 'Scripts', rel)), `仓库 Scripts/ 缺少文件：${rel}`);
  }
  assert.ok(installSh.includes('cli/lib'), 'install-mac.sh 必须创建 cli/lib 目录');
});
