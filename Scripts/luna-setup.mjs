#!/usr/bin/env node

/**
 * Luna Agent 电脑端一键安装、扫码直连（luna-pair-v3）与一键体检 CLI
 *
 * 子命令：
 *   setup   （默认）检测或接管本机助手引擎 → 自动配通手机可达通道 → 置顶弹出高清二维码
 *   pair    立即签发 5 分钟一次性安全配对码并弹出二维码窗（附终端二维码兜底）
 *   doctor  一键 7 项体检（加 --fix 自动安全自愈，绝不拉起已主动停用的服务）
 *   status  查看本机助手运行状态与手机可达通道
 *   devices 查看已连接手机列表（加 --revoke <id> 独立吊销单台设备）
 */

import { execFileSync, spawn } from 'node:child_process';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  checkMacSleepPolicy,
  findOpenMausBotBinary,
  inspectLaunchAgents,
  printDoctorResults,
  runDoctorChecks,
} from './lib/setup-diagnostics.mjs';
import {
  appendLog,
  collectReachableEndpoints,
  DEFAULT_PORT,
  detectTailscaleDNSName,
  fetchJson,
  isLoopbackOrInvalidHost,
  isPrivateIPv4,
  normalizeEndpointURL,
  redactSecrets,
} from './lib/setup-network.mjs';
import {
  buildLunaPairV3Payload,
  checkModelsReady,
  createPairingMicroServer,
  decodeLunaPairV3URI,
  encodeLunaPairV3URI,
  formatSafetyCode,
  guideFirstModelSetup,
  isAllowedMicroPageHost,
  isAllowedMicroPageOrigin,
  listOpenPairings,
  listSessions,
  mintPairingCode,
  probeLocalEngine,
} from './lib/setup-pairing.mjs';
import { renderQRSvg, renderQRTerminal } from './luna-qr-terminal.mjs';
import { buildMicroPageHTML, PAIRING_TTL_MS } from './luna-setup-html.mjs';

export {
  buildLunaPairV3Payload,
  buildMicroPageHTML,
  checkMacSleepPolicy,
  checkModelsReady,
  collectReachableEndpoints,
  createPairingMicroServer,
  decodeLunaPairV3URI,
  detectTailscaleDNSName,
  encodeLunaPairV3URI,
  findOpenMausBotBinary,
  formatSafetyCode,
  guideFirstModelSetup,
  inspectLaunchAgents,
  isAllowedMicroPageHost,
  isAllowedMicroPageOrigin,
  isLoopbackOrInvalidHost,
  isPrivateIPv4,
  listOpenPairings,
  listSessions,
  mintPairingCode,
  normalizeEndpointURL,
  probeLocalEngine,
  redactSecrets,
  runDoctorChecks,
};

const MICRO_PAGE_MAX_LIFETIME_MS = 15 * 60 * 1000; // 15 分钟兜底自动销毁

function printHeader() {
  console.log('');
  console.log('  Luna Agent 电脑端一键安装');
  console.log('  ──────────────────────────────────────────');
}

function printStep(index, status, text) {
  const icon = status === 'done' ? '✓' : status === 'active' ? '●' : status === 'warn' ? '!' : '✗';
  console.log(`  ${icon}  [${index}/4] ${text}`);
}

function openMicroPageInBrowser(pageUrl) {
  if (process.platform !== 'darwin') return;
  try {
    const opener = spawn('open', [pageUrl], { detached: true, stdio: 'ignore' });
    opener.unref();
  } catch (err) {
    appendLog(`open micro-page browser fallback to terminal QR: ${err?.message || err}`);
  }
}

async function runPairFlow(opts) {
  const port = Number(opts.port || DEFAULT_PORT);
  const probe = await probeLocalEngine(port);
  if (!probe.running) {
    console.error('\n  ✗  暂时联系不上电脑端助手引擎');
    console.error('     怎么解决：先运行 luna doctor --fix 自动拉起服务，然后再试。\n');
    process.exitCode = 1;
    return;
  }

  const tailscaleDns = detectTailscaleDNSName();
  const modelStatus = await checkModelsReady(port);
  if (!modelStatus.ready && !opts.skipModelGuide) {
    await guideFirstModelSetup({
      port,
      bin: findOpenMausBotBinary(),
      interactive: Boolean(process.stdin.isTTY && process.stdout.isTTY && !opts.once),
    });
  }
  const finalModelStatus = modelStatus.ready ? modelStatus : await checkModelsReady(port);
  const modelNotice = finalModelStatus.ready
    ? ''
    : '小贴士：连上后在设置里登录 1 个 AI 账号或填入 Key，就能马上开聊';
  const baselineIds = new Set((await listSessions(port)).map((s) => s.id));

  let currentState = null;
  let isPaired = false;
  let pairedDeviceLabel = '';

  const issueFreshPairing = async () => {
    const minted = await mintPairingCode(port, { label: 'Luna Agent', ttlMs: PAIRING_TTL_MS });
    const endpoints = collectReachableEndpoints({
      port,
      tailscaleDnsName: tailscaleDns,
      publicUrl: opts.publicUrl || minted.publicUrl || null,
    });
    if (endpoints.length === 0) {
      throw new Error(
        '当前电脑没有检测到手机可访问的网络地址，请先连接 Wi-Fi 或开启外出通道后重试。',
      );
    }
    const payload = buildLunaPairV3Payload({
      pairCode: minted.credential,
      expiresAt: minted.expiresAt,
      envId: probe.environmentId,
      host: probe.serverName || minted.serverName || os.hostname(),
      endpoints,
    });
    const uri = encodeLunaPairV3URI(payload);
    const hasRemote = endpoints.some((e) => e.kind === 'tailnet' || e.kind === 'tunnel');
    currentState = {
      id: minted.id,
      uri,
      svg: renderQRSvg(uri, { ecLevel: 'M', sizePx: 248 }),
      safetyCode: formatSafetyCode(minted.code, minted.credential),
      expiresAtMs: Date.parse(minted.expiresAt) || Date.now() + PAIRING_TTL_MS,
      hostName: payload.host,
      channelSummary: hasRemote
        ? '同 Wi-Fi 局域网直连 · 外出自动切加密通道'
        : '同 Wi-Fi 局域网直连（手机与电脑连同一个 Wi-Fi 即可）',
      endpoints,
    };
    return currentState;
  };

  await issueFreshPairing();
  if (opts.stepOutput) printStep(4, 'done', '手机配对二维码已弹出');

  console.log('');
  console.log('  ✓  电脑端已就绪，二维码已弹出！');
  console.log('');
  console.log(renderQRTerminal(currentState.uri, { ecLevel: 'L', margin: 2, indent: '     ' }));
  console.log('');
  console.log('  下一步：打开手机上的 Luna，对准二维码，3 秒直连进入聊天。');
  console.log(`  🔒 安全码：${currentState.safetyCode} · ${currentState.channelSummary}`);
  console.log('');
  console.log('  以后想再看二维码，输入 luna-pair 即可。');

  if (opts.once) return;

  const server = createPairingMicroServer({
    getState: () => currentState,
    getPairedStatus: () => ({ paired: isPaired, deviceLabel: pairedDeviceLabel }),
    onRefresh: issueFreshPairing,
    modelNotice,
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const addr = server.address();
  if (!opts.noOpen) openMicroPageInBrowser(`http://127.0.0.1:${addr.port}/`);

  let closed = false;
  const cleanup = () => {
    if (closed) return;
    closed = true;
    clearInterval(pollTimer);
    clearTimeout(maxTimer);
    currentState = null;
    try {
      server.close();
    } catch (err) {
      appendLog(`micro-page server close skipped: ${err?.message || err}`);
    }
  };

  const exitCleanly = () => {
    cleanup();
    process.exit(0);
  };
  process.once('SIGINT', exitCleanly);
  process.once('SIGTERM', exitCleanly);

  const pollTimer = setInterval(async () => {
    try {
      const sessions = await listSessions(port);
      const newlyPaired = sessions.find((s) => s?.id && !baselineIds.has(s.id));
      if (newlyPaired) {
        isPaired = true;
        pairedDeviceLabel = newlyPaired.label || '你的手机';
        console.log(`\n  ✓  已连上 ${pairedDeviceLabel}！正在收起二维码窗口…\n`);
        setTimeout(exitCleanly, 4500);
        return;
      }
      if (currentState && Date.now() >= currentState.expiresAtMs - 10_000) {
        await issueFreshPairing();
      }
    } catch (err) {
      appendLog(`pairing poll transient error: ${err?.message || err}`);
    }
  }, 1000);

  const maxTimer = setTimeout(() => {
    console.log('\n  二维码窗口已自动安全关闭，如需再次配对请输入 luna-pair。\n');
    exitCleanly();
  }, MICRO_PAGE_MAX_LIFETIME_MS);
}

async function waitForEngineReady(port, maxSeconds = 15) {
  for (let i = 0; i < maxSeconds; i += 1) {
    await new Promise((r) => setTimeout(r, 1000));
    const check = await probeLocalEngine(port);
    if (check.running) return true;
  }
  return false;
}

async function runSetupFlow(opts) {
  printHeader();
  const nodeMajor = Number(process.versions.node.split('.')[0]) || 0;
  printStep(1, nodeMajor >= 22 ? 'done' : 'warn', '电脑环境检查完成');

  const port = Number(opts.port || DEFAULT_PORT);
  const probe = await probeLocalEngine(port);
  if (probe.running) {
    printStep(2, 'done', '检测到本机已有运行中的助手引擎（已保留原配置，不覆盖）');
    printStep(3, 'done', '手机扫码直连通道已就绪');
    await runPairFlow({ ...opts, stepOutput: true });
    return;
  }

  if (inspectLaunchAgents().some((a) => a.disabled)) {
    printStep(2, 'warn', '检测到电脑端服务处于手动停用状态，未自动改动');
    console.log('\n  如需恢复，请手动启动助手引擎后再运行 luna-pair。\n');
    return;
  }

  const bin = findOpenMausBotBinary();
  if (!bin) {
    printStep(2, 'fail', '尚未安装助手引擎');
    console.error('\n  怎么解决：请直接运行 1 行安装命令自动完成安装。');
    process.exitCode = 1;
    return;
  }

  printStep(2, 'done', '助手引擎已装好并自动配通');
  printStep(3, 'active', '正在开启手机扫码直连通道…');

  if (!opts.noService) {
    try {
      execFileSync(bin, ['service', 'install'], { timeout: 15_000, stdio: 'ignore' });
    } catch (err) {
      appendLog(`service install skipped: ${err?.message || err}`);
    }
  }

  const child = spawn(bin, ['serve', '--lan', '--port', String(port)], {
    detached: true,
    stdio: 'ignore',
  });
  child.unref();

  if (!(await waitForEngineReady(port))) {
    printStep(3, 'fail', '助手引擎启动超时');
    console.error('\n  怎么解决：请运行 luna doctor --fix 查看原因并自动修复。\n');
    process.exitCode = 1;
    return;
  }

  await runPairFlow({ ...opts, stepOutput: true });
}

async function runDevicesFlow(opts) {
  const port = Number(opts.port || DEFAULT_PORT);
  if (opts.revoke) {
    const res = await fetchJson(
      `http://127.0.0.1:${port}/api/auth/sessions/${encodeURIComponent(opts.revoke)}`,
      { method: 'DELETE' },
    );
    if (res.ok) {
      console.log('  ✓  已移除该设备的连接权限，不影响其他已连设备。');
    } else {
      console.error('  ✗  未能移除该设备，请确认设备编号是否正确。');
      process.exitCode = 1;
    }
    return;
  }
  const sessions = await listSessions(port);
  console.log('');
  console.log(`  已连接设备（共 ${sessions.length} 台）`);
  console.log('  ──────────────────────────────────────────');
  if (sessions.length === 0) {
    console.log('  暂无已连接手机，输入 luna-pair 即可扫码连接。');
  } else {
    for (const s of sessions) {
      console.log(`  •  ${s.label || '未命名设备'}  (编号: ${s.id})`);
    }
    console.log('\n  如需单独移除某台设备：luna devices --revoke <编号>');
  }
  console.log('');
}

async function runStatusFlow(opts) {
  const port = Number(opts.port || DEFAULT_PORT);
  const probe = await probeLocalEngine(port);
  const endpoints = collectReachableEndpoints({
    port,
    tailscaleDnsName: detectTailscaleDNSName(),
  });
  console.log('');
  console.log('  Luna Agent 电脑端状态');
  console.log('  ──────────────────────────────────────────');
  console.log(
    `  ${probe.running ? '✓' : '✗'}  助手引擎：${probe.running ? '在线运行中' : '未运行'}`,
  );
  console.log(
    `  ${endpoints.length > 0 ? '✓' : '!'}  手机可达通道：${endpoints.length > 0 ? `${endpoints.length} 条就绪` : '未检测到可用网络'}`,
  );
  if (probe.running) {
    const sessions = await listSessions(port);
    console.log(`  ✓  已配对手机：${sessions.length} 台`);
  }
  console.log('');
}

const BOOL_CLI_FLAGS = {
  '--fix': 'fix',
  '--no-open': 'noOpen',
  '--no-service': 'noService',
  '--skip-service': 'noService',
  '--once': 'once',
  '--skip-model-guide': 'skipModelGuide',
};

const VALUE_CLI_FLAGS = {
  '--public-url': 'publicUrl',
  '--revoke': 'revoke',
};

function parsePortValue(rawPort) {
  if (!rawPort || !/^[1-9][0-9]*$/.test(rawPort)) {
    throw new Error(`端口号无效：${rawPort ?? '(空)'}（请填写 1 到 65535 之间的整数）`);
  }
  const parsedPort = Number(rawPort);
  if (!Number.isInteger(parsedPort) || parsedPort < 1 || parsedPort > 65535) {
    throw new Error(`端口号超出范围：${rawPort}（请填写 1 到 65535 之间的整数）`);
  }
  return parsedPort;
}

export function parseCLIArgs(argv) {
  const args = [...argv];
  const opts = {
    command: 'setup',
    port: DEFAULT_PORT,
    fix: false,
    noOpen: false,
    noService: false,
    once: false,
    skipModelGuide: false,
    publicUrl: null,
    revoke: null,
  };
  if (args[0] && !args[0].startsWith('-')) {
    opts.command = args.shift();
  }
  for (let i = 0; i < args.length; i += 1) {
    const a = args[i];
    if (a === '--port') {
      opts.port = parsePortValue(args[++i]);
    } else if (Object.hasOwn(BOOL_CLI_FLAGS, a)) {
      opts[BOOL_CLI_FLAGS[a]] = true;
    } else if (Object.hasOwn(VALUE_CLI_FLAGS, a) && args[i + 1]) {
      opts[VALUE_CLI_FLAGS[a]] = args[++i];
    } else if (a === '-h' || a === '--help') {
      opts.command = 'help';
    }
  }
  return opts;
}

function printHelp() {
  console.log(`
  Luna Agent 电脑端管理工具

  用法：
    luna setup              一键检查/启动电脑端并弹出手机扫码二维码
    luna pair               立即弹出新的 5 分钟安全配对二维码
    luna doctor [--fix]     一键 7 项体检（加 --fix 自动安全修复）
    luna status             查看电脑端运行与连接状态
    luna devices            查看已连接手机（--revoke <编号> 单独移除）

  选项：
    --port <端口>           指定本机引擎端口（默认 8799）
    --no-open               不自动弹出浏览器窗口（仅终端显示二维码）
    --no-service            跳过开机自动运行配置
`);
}

async function runDoctorCommand(opts) {
  const res = await runDoctorChecks({ port: opts.port, fix: opts.fix });
  printDoctorResults(res);
  if (res.some((r) => r.status === 'fail')) process.exitCode = 1;
}

const COMMAND_HANDLERS = {
  help: printHelp,
  pair: runPairFlow,
  doctor: runDoctorCommand,
  status: runStatusFlow,
  devices: runDevicesFlow,
};

async function main() {
  const opts = parseCLIArgs(process.argv.slice(2));
  try {
    const handler = Object.hasOwn(COMMAND_HANDLERS, opts.command)
      ? COMMAND_HANDLERS[opts.command]
      : runSetupFlow;
    await handler(opts);
  } catch (err) {
    appendLog(`CLI error: ${err?.stack || err?.message || err}`);
    console.error(`\n  ✗  ${err?.message || '操作遇到一点问题'}`);
    console.error('     怎么解决：运行 luna doctor --fix 自动体检修复，或稍后再试。\n');
    process.exitCode = 1;
  }
}

const isDirectRun =
  process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isDirectRun) {
  main();
}
