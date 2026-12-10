import { execFileSync, spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  appendLog,
  collectReachableEndpoints,
  DEFAULT_PORT,
  detectTailscaleDNSName,
  fetchJson,
} from './setup-network.mjs';
import { checkModelsReady, probeLocalEngine } from './setup-pairing.mjs';

export function inspectLaunchAgents(homeDir = os.homedir()) {
  const dir = path.join(homeDir, 'Library', 'LaunchAgents');
  const found = [];
  if (!fs.existsSync(dir)) return found;
  for (const name of fs.readdirSync(dir)) {
    if (!/openmausbot|mausbot|luna/i.test(name) || !name.endsWith('.plist')) continue;
    const full = path.join(dir, name);
    let disabled = false;
    try {
      const content = fs.readFileSync(full, 'utf8');
      if (/<key>Disabled<\/key>\s*<true\s*\/>/i.test(content)) disabled = true;
    } catch (err) {
      appendLog(`inspectLaunchAgents read skipped (${name}): ${err?.message || err}`);
    }
    found.push({ name, path: full, disabled });
  }
  return found;
}

export function findOpenMausBotBinary() {
  const isolatedBin = path.join(
    os.homedir(),
    '.local',
    'share',
    'luna-agent',
    'runtime',
    'node_modules',
    '.bin',
    'openmausbot',
  );
  if (fs.existsSync(isolatedBin)) return isolatedBin;
  const userBin = path.join(os.homedir(), '.local', 'bin', 'openmausbot');
  if (fs.existsSync(userBin)) return userBin;
  try {
    const resolved = execFileSync('which', ['openmausbot'], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
    }).trim();
    if (resolved) return resolved;
  } catch (err) {
    appendLog(`openmausbot not found in PATH: ${err?.message || err}`);
  }
  return null;
}

export function checkMacSleepPolicy({ platform = process.platform, execFn = execFileSync } = {}) {
  if (platform !== 'darwin') {
    return {
      id: 'sleep',
      status: 'ok',
      title: '电源防休眠检查已跳过',
      detail: '如需手机随时连上电脑，请保持电脑不自动休眠',
    };
  }
  try {
    const out = execFn('pmset', ['-g', 'custom'], {
      timeout: 2000,
      stdio: ['ignore', 'pipe', 'ignore'],
      encoding: 'utf8',
    });
    const acSection = out.split(/AC Power:/i)[1] || out;
    const match = acSection.match(/^\s*sleep\s+(\d+)/m);
    const sleepMinutes = match ? Number(match[1]) : null;
    if (sleepMinutes === 0) {
      return {
        id: 'sleep',
        status: 'ok',
        title: 'Mac 插电防休眠已开启',
        detail: '离开电脑或熄屏时，手机也能稳定保持在线',
      };
    }
    if (typeof sleepMinutes === 'number' && sleepMinutes > 0) {
      return {
        id: 'sleep',
        status: 'warn',
        title: `Mac 插电闲置 ${sleepMinutes} 分钟后会自动休眠`,
        detail:
          '休眠后手机会暂时连不上；建议在「系统设置 → 电池 / 节能」开启“显示器关闭时防止自动进入睡眠”',
      };
    }
  } catch (err) {
    appendLog(`pmset sleep check fallback: ${err?.message || err}`);
  }
  return {
    id: 'sleep',
    status: 'warn',
    title: '建议开启 Mac 插电防休眠',
    detail: '在「系统设置 → 电池 / 节能」开启“显示器关闭时防止自动进入睡眠”，可避免熄屏后手机断连',
  };
}

function checkNodeVersion(nodeVersion) {
  const nodeMajor = Number(String(nodeVersion).split('.')[0]) || 0;
  if (nodeMajor >= 24) {
    return { id: 'node', status: 'ok', title: '运行环境正常', detail: `Node v${nodeVersion}` };
  }
  if (nodeMajor >= 22) {
    return {
      id: 'node',
      status: 'warn',
      title: '运行环境可用（建议升级）',
      detail: `当前 v${nodeVersion}，官方助手引擎推荐 24+`,
    };
  }
  return {
    id: 'node',
    status: 'fail',
    title: '运行环境版本偏低',
    detail: '请重新运行一键安装命令自动补齐隔离运行环境',
  };
}

async function checkAndFixEngine({ port, fix, hasExplicitlyDisabledAgent, probeFn, binaryFn }) {
  let probe = await probeFn(port);
  if (!probe.running && fix) {
    if (hasExplicitlyDisabledAgent) {
      return {
        probe,
        item: {
          id: 'engine',
          status: 'warn',
          title: '检测到你曾主动停用电脑端助手',
          detail: '已尊重你的停用设置，不会自动拉起；如需恢复请手动启动',
        },
      };
    }
    const bin = binaryFn();
    if (bin) {
      try {
        const child = spawn(bin, ['serve', '--lan', '--port', String(port)], {
          detached: true,
          stdio: 'ignore',
        });
        child.unref();
        await new Promise((r) => setTimeout(r, 2500));
        probe = await probeFn(port);
      } catch (err) {
        appendLog(`doctor fix start engine error: ${err?.message || err}`);
      }
    }
  }
  const item = probe.running
    ? { id: 'engine', status: 'ok', title: '电脑端助手引擎在线', detail: '本机服务响应正常' }
    : {
        id: 'engine',
        status: 'fail',
        title: '电脑端助手引擎未运行',
        detail: '运行 luna doctor --fix 可自动拉起，或重新执行一键安装',
      };
  return { probe, item };
}

async function checkModelsStep(running, port, fix, fetchFn) {
  if (!running) {
    return {
      id: 'models',
      status: 'warn',
      title: 'AI 账号暂无法检查',
      detail: '需先启动电脑端助手引擎',
    };
  }
  const modelState = await checkModelsReady(port, fetchFn);
  if (modelState.ready) {
    return {
      id: 'models',
      status: 'ok',
      title: 'AI 账号与模型已就绪',
      detail: `已配置 ${modelState.count} 组可用模型通道`,
    };
  }
  return {
    id: 'models',
    status: 'warn',
    title: '还没有连上 AI 账号（暂无法回复消息）',
    detail: fix
      ? '请运行 luna setup 选择「登录已有 AI 账号」或「粘贴 API Key」，也可在手机设置里直接配置'
      : '运行 luna setup 可 1 步登录 AI 账号或粘贴 API Key，连上即可发消息',
  };
}

function checkServiceStep(agents, hasExplicitlyDisabledAgent) {
  if (agents.length > 0 && !hasExplicitlyDisabledAgent) {
    return {
      id: 'service',
      status: 'ok',
      title: '开机自动保持在线已开启',
      detail: '电脑重启后手机也能直接连上',
    };
  }
  if (hasExplicitlyDisabledAgent) {
    return {
      id: 'service',
      status: 'warn',
      title: '开机自启已被手动停用',
      detail: '保持停用状态，未自动改动',
    };
  }
  return {
    id: 'service',
    status: 'warn',
    title: '尚未开启开机自动运行',
    detail: '重启电脑后需手动启动；重新运行 luna setup 可自动开启开机保持在线',
  };
}

async function checkPairingStep(running, port, fetchFn) {
  if (!running) {
    return {
      pairingPublicUrl: null,
      item: {
        id: 'pairing',
        status: 'warn',
        title: '扫码配对暂无法检查',
        detail: '需先启动电脑端助手引擎',
      },
    };
  }
  const pInfo = await fetchFn(`http://127.0.0.1:${port}/api/auth/pairing`, {}, 2500);
  if (pInfo.ok) {
    return {
      pairingPublicUrl: pInfo.body?.publicUrl || null,
      item: {
        id: 'pairing',
        status: 'ok',
        title: '安全扫码配对功能正常',
        detail: '支持 5 分钟一次性安全码',
      },
    };
  }
  return {
    pairingPublicUrl: null,
    item: {
      id: 'pairing',
      status: 'fail',
      title: '安全扫码配对接口异常',
      detail: '请升级本机助手引擎到最新版本后重试',
    },
  };
}

function checkNetworkStep(port, pairingPublicUrl, tailscaleFn, endpointsFn) {
  const tsDns = tailscaleFn();
  const endpoints = endpointsFn({ port, tailscaleDnsName: tsDns, publicUrl: pairingPublicUrl });
  if (endpoints.length > 0) {
    const hasRemote = endpoints.some((e) => e.kind === 'tailnet' || e.kind === 'tunnel');
    return {
      id: 'network',
      status: 'ok',
      title: hasRemote ? '局域网与外出双通道已打通' : '同 Wi-Fi 局域网直连已就绪',
      detail: `已就绪 ${endpoints.length} 条手机可达通道（已自动过滤仅本机地址）`,
    };
  }
  return {
    id: 'network',
    status: 'fail',
    title: '未找到手机可达的网络通道',
    detail: '请确认电脑已连上 Wi-Fi，或开启 Tailscale / 外出访问通道',
  };
}

async function checkDevicesStep(running, port, fetchFn) {
  if (!running) {
    return {
      id: 'devices',
      status: 'warn',
      title: '设备列表暂无法读取',
      detail: '需先启动电脑端助手引擎',
    };
  }
  const sessions = await fetchFn(`http://127.0.0.1:${port}/api/auth/sessions`, {}, 2500);
  const count = Array.isArray(sessions.body?.sessions) ? sessions.body.sessions.length : 0;
  return {
    id: 'devices',
    status: 'ok',
    title: `当前已配对 ${count} 台设备`,
    detail:
      count > 0 ? '随时可用 luna devices 管理或单独移除设备' : '运行 luna-pair 即可让手机扫码直连',
  };
}

export async function runDoctorChecks({
  port = DEFAULT_PORT,
  fix = false,
  nodeVersion = process.versions.node,
  probeFn = probeLocalEngine,
  fetchFn = fetchJson,
  launchAgentsFn = inspectLaunchAgents,
  endpointsFn = collectReachableEndpoints,
  tailscaleFn = detectTailscaleDNSName,
  binaryFn = findOpenMausBotBinary,
  sleepCheckFn = checkMacSleepPolicy,
} = {}) {
  const agents = launchAgentsFn();
  const hasExplicitlyDisabledAgent = agents.some((a) => a.disabled);
  const engineRes = await checkAndFixEngine({
    port,
    fix,
    hasExplicitlyDisabledAgent,
    probeFn,
    binaryFn,
  });
  const running = engineRes.probe.running;
  const pairingRes = await checkPairingStep(running, port, fetchFn);

  return [
    checkNodeVersion(nodeVersion),
    engineRes.item,
    await checkModelsStep(running, port, fix, fetchFn),
    checkServiceStep(agents, hasExplicitlyDisabledAgent),
    pairingRes.item,
    checkNetworkStep(port, pairingRes.pairingPublicUrl, tailscaleFn, endpointsFn),
    await checkDevicesStep(running, port, fetchFn),
    sleepCheckFn(),
  ];
}

export function printDoctorResults(results) {
  console.log('');
  console.log('  Luna Agent 电脑端体检结果');
  console.log('  ──────────────────────────────────────────');
  for (const r of results) {
    const icon = r.status === 'ok' ? '✓' : r.status === 'warn' ? '!' : '✗';
    console.log(`  ${icon}  ${r.title}`);
    if (r.detail) console.log(`     ${r.detail}`);
  }
  const hasFail = results.some((r) => r.status === 'fail');
  console.log('');
  if (hasFail) {
    console.log('  建议：运行 luna doctor --fix 尝试自动修复，或按上方提示检查网络。');
  } else {
    console.log('  一切就绪！输入 luna-pair 即可弹出手机扫码二维码。');
  }
  console.log('');
}
