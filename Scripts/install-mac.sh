#!/usr/bin/env bash
set -euo pipefail

# Luna Agent 电脑端一键安装脚本（macOS · 零 Docker · 隔离环境 · 绝不覆盖既有配置）
#
# 一行命令上手：
#   curl -fsSL https://raw.githubusercontent.com/stonecccc/luna-agent/main/Scripts/install-mac.sh | bash
#
# 可选参数：
#   --port <端口>       本机引擎端口（默认 8799）
#   --no-open           不自动弹出浏览器窗口（仅终端显示二维码）
#   --skip-service      跳过开机自动运行配置
#   --dry-run           仅演练检查步骤，不实际下载或修改任何文件
#   -h, --help          显示帮助

LUNA_PORT="${LUNA_PORT:-8799}"
LUNA_REPO_RAW_BASE="${LUNA_REPO_RAW_BASE:-https://raw.githubusercontent.com/stonecccc/luna-agent/main/Scripts}"
LUNA_HOME="${LUNA_HOME:-$HOME/.local/share/luna-agent}"
LUNA_BIN_DIR="${LUNA_BIN_DIR:-$HOME/.local/bin}"
LUNA_LOG_FILE="${TMPDIR:-/tmp}/luna-install.log"
NO_OPEN=0
SKIP_SERVICE=0
DRY_RUN=0

usage() {
  cat <<'EOF'
Luna Agent 电脑端一键安装（macOS · 零 Docker）

用法：
  curl -fsSL https://raw.githubusercontent.com/stonecccc/luna-agent/main/Scripts/install-mac.sh | bash

选项：
  --port <端口>       指定本机引擎端口（默认 8799）
  --no-open           不自动弹出浏览器窗口，仅在终端显示二维码
  --skip-service      不自动配置开机保持在线
  --dry-run           仅演练环境与冲突检查，不改动文件
  -h, --help          显示此帮助
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --port)
      if [[ $# -lt 2 ]]; then
        echo "  ✗  --port 后面请填写 1 到 65535 之间的端口号" >&2
        exit 1
      fi
      LUNA_PORT="$2"
      shift 2
      ;;
    --no-open) NO_OPEN=1; shift ;;
    --skip-service|--no-service) SKIP_SERVICE=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "  ✗  不认识的参数：$1（可用 --help 查看说明）" >&2; exit 1 ;;
  esac
done

if ! [[ "$LUNA_PORT" =~ ^[1-9][0-9]*$ ]] || (( LUNA_PORT < 1 || LUNA_PORT > 65535 )); then
  echo "  ✗  端口号无效：${LUNA_PORT}（请填写 1 到 65535 之间的整数）" >&2
  exit 1
fi

umask 077
: > "$LUNA_LOG_FILE" 2>/dev/null || true

log_silent() {
  printf '[%s] %s\n' "$(date -u +"%Y-%m-%dT%H:%M:%SZ")" "$*" >> "$LUNA_LOG_FILE" 2>/dev/null || true
}

fail_human() {
  local what="$1"
  local fix="$2"
  echo "" >&2
  echo "  ✗  ${what}" >&2
  echo "     怎么解决：${fix}" >&2
  echo "" >&2
  exit 1
}

step_line() {
  local icon="$1"
  local idx="$2"
  local msg="$3"
  printf '  %s  [%s/4] %s\n' "$icon" "$idx" "$msg"
}

check_engine_running() {
  curl -fsS --max-time 2 "http://127.0.0.1:${LUNA_PORT}/api/health" >/dev/null 2>&1 \
    || curl -fsS --max-time 2 "http://127.0.0.1:${LUNA_PORT}/api/bots?messages=0" >/dev/null 2>&1
}

detect_node_major() {
  local bin="$1"
  if [[ -x "$bin" ]]; then
    "$bin" -p 'Number(process.versions.node.split(".")[0]) || 0' 2>/dev/null || echo 0
  else
    echo 0
  fi
}

resolve_existing_node() {
  local candidate major
  for candidate in \
    "${LUNA_HOME}/node/bin/node" \
    "$(command -v node 2>/dev/null || true)" \
    "/opt/homebrew/bin/node" \
    "/usr/local/bin/node"; do
    [[ -n "$candidate" && -x "$candidate" ]] || continue
    major="$(detect_node_major "$candidate")"
    if [[ "$major" -ge 24 ]]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

install_isolated_node24() {
  local arch node_arch index_json version_tag tarball_url tmp_tgz
  arch="$(uname -m)"
  case "$arch" in
    arm64|aarch64) node_arch="arm64" ;;
    x86_64) node_arch="x64" ;;
    *) fail_human "暂不支持这台电脑的芯片架构（${arch}）" "请在 Apple Silicon 或 Intel Mac 上运行。" ;;
  esac

  version_tag="${LUNA_NODE_VERSION:-}"
  if [[ -z "$version_tag" ]]; then
    index_json="$(curl -fsSL --max-time 15 "https://nodejs.org/dist/index.json" 2>>"$LUNA_LOG_FILE" || true)"
    version_tag="$(printf '%s' "$index_json" | grep -oE '"version":"v24\.[0-9]+\.[0-9]+"' | head -n 1 | cut -d'"' -f4 || true)"
  fi
  [[ -n "$version_tag" ]] || version_tag="v24.1.0"

  tarball_url="https://nodejs.org/dist/${version_tag}/node-${version_tag}-darwin-${node_arch}.tar.gz"
  log_silent "Downloading isolated Node ${version_tag} (${node_arch})"

  mkdir -p "${LUNA_HOME}/node"
  tmp_tgz="$(mktemp "${TMPDIR:-/tmp}/luna-node.tar.gz.XXXXXX")"
  if ! curl -fsSL --max-time 180 "$tarball_url" -o "$tmp_tgz" 2>>"$LUNA_LOG_FILE"; then
    rm -f "$tmp_tgz"
    fail_human "下载电脑端运行环境失败" "请检查网络是否通畅，稍后再重新粘贴这行命令重试。"
  fi

  tar -xzf "$tmp_tgz" -C "${LUNA_HOME}/node" --strip-components=1 >>"$LUNA_LOG_FILE" 2>&1 || {
    rm -f "$tmp_tgz"
    fail_human "解压电脑端运行环境失败" "请确认磁盘剩余空间充足后重试。"
  }
  rm -f "$tmp_tgz"
  echo "${LUNA_HOME}/node/bin/node"
}

install_cli_files() {
  local script_dir=""
  local rel=""
  local staging_dir=""
  local cli_files=(
    "luna-setup.mjs"
    "luna-setup-html.mjs"
    "luna-qr-terminal.mjs"
    "lib/setup-diagnostics.mjs"
    "lib/setup-network.mjs"
    "lib/setup-pairing.mjs"
  )
  mkdir -p "${LUNA_HOME}/cli/lib" "${LUNA_BIN_DIR}"

  if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  fi

  local all_local_present=0
  if [[ -n "$script_dir" ]]; then
    all_local_present=1
    for rel in "${cli_files[@]}"; do
      if [[ ! -f "${script_dir}/${rel}" ]]; then
        all_local_present=0
        break
      fi
    done
  fi

  staging_dir="$(mktemp -d "${TMPDIR:-/tmp}/luna-cli.XXXXXX")"
  mkdir -p "${staging_dir}/lib"
  if [[ "$all_local_present" -eq 1 ]]; then
    for rel in "${cli_files[@]}"; do
      cp -f "${script_dir}/${rel}" "${staging_dir}/${rel}"
    done
  else
    for rel in "${cli_files[@]}"; do
      if ! curl -fsSL --max-time 30 "${LUNA_REPO_RAW_BASE}/${rel}" -o "${staging_dir}/${rel}" 2>>"$LUNA_LOG_FILE"; then
        rm -rf "$staging_dir"
        fail_human "拉取安装组件失败（${rel}）" "请检查网络能否访问 GitHub，稍后重试。"
      fi
    done
  fi
  for rel in "${cli_files[@]}"; do
    mv -f "${staging_dir}/${rel}" "${LUNA_HOME}/cli/${rel}"
  done
  rm -rf "$staging_dir"
  chmod 755 "${LUNA_HOME}/cli/luna-setup.mjs" "${LUNA_HOME}/cli/luna-qr-terminal.mjs"

  local escaped_node escaped_setup
  escaped_node="$(printf '%q' "${NODE_BIN}")"
  escaped_setup="$(printf '%q' "${LUNA_HOME}/cli/luna-setup.mjs")"
  cat > "${LUNA_BIN_DIR}/luna" <<EOF
#!/usr/bin/env bash
exec ${escaped_node} ${escaped_setup} "\$@"
EOF
  cat > "${LUNA_BIN_DIR}/luna-pair" <<EOF
#!/usr/bin/env bash
exec ${escaped_node} ${escaped_setup} pair "\$@"
EOF
  chmod 755 "${LUNA_BIN_DIR}/luna" "${LUNA_BIN_DIR}/luna-pair"
}

echo ""
echo "  Luna Agent 电脑端一键安装"
echo "  ──────────────────────────────────────────"

# [1/4] 电脑环境检查
if [[ "$(uname -s)" != "Darwin" ]]; then
  fail_human "此一键脚本目前仅用于 Mac 电脑" "Linux 或服务器自托管请查看文档中的高级部署指南。"
fi

EXISTING_ENGINE=0
if check_engine_running; then
  EXISTING_ENGINE=1
  log_silent "Detected running local engine on port ${LUNA_PORT}; entering non-destructive takeover mode."
fi

NODE_BIN=""
if NODE_BIN="$(resolve_existing_node)"; then
  log_silent "Reusing existing Node >= 24: ${NODE_BIN}"
else
  # 若本机已有运行中引擎且存在 Node >= 22，则优先轻装复用避免不必要下载
  SYS_NODE="$(command -v node 2>/dev/null || true)"
  if [[ "$EXISTING_ENGINE" -eq 1 && -n "$SYS_NODE" && "$(detect_node_major "$SYS_NODE")" -ge 22 ]]; then
    NODE_BIN="$SYS_NODE"
    log_silent "Existing engine running; reusing Node >= 22 for pairing CLI: ${NODE_BIN}"
  elif [[ "$DRY_RUN" -eq 1 ]]; then
    NODE_BIN="${LUNA_HOME}/node/bin/node"
    log_silent "Dry run: would install isolated Node 24 to ${NODE_BIN}"
  else
    step_line "●" "1" "正在准备电脑端运行环境（首次约需 15 秒）…"
    NODE_BIN="$(install_isolated_node24)"
  fi
fi
step_line "✓" "1" "电脑环境检查完成"

if [[ "$DRY_RUN" -eq 1 ]]; then
  if [[ "$EXISTING_ENGINE" -eq 1 ]]; then
    step_line "✓" "2" "检测到本机已有运行中的助手引擎（演练模式：将保留原配置，不覆盖）"
  else
    step_line "✓" "2" "演练模式：将在隔离目录安装官方助手引擎"
  fi
  step_line "✓" "3" "演练模式：已确认手机扫码直连通道就绪方案"
  step_line "✓" "4" "演练模式完成（未改动任何文件）"
  echo ""
  exit 0
fi

# [2/4] 助手引擎准备（先探测既有实例，绝不覆盖破坏老用户配置）
if [[ "$EXISTING_ENGINE" -eq 1 ]]; then
  step_line "✓" "2" "检测到已有运行中的助手引擎（已保留原配置，不覆盖）"
else
  NPM_BIN="$(dirname "$NODE_BIN")/npm"
  if [[ ! -x "$NPM_BIN" ]]; then
    NPM_BIN="$(command -v npm 2>/dev/null || true)"
  fi
  OMB_BIN="${LUNA_HOME}/runtime/node_modules/.bin/openmausbot"
  if [[ ! -x "$OMB_BIN" ]] && ! command -v openmausbot >/dev/null 2>&1; then
    step_line "●" "2" "正在安静安装助手引擎，请稍候…"
    mkdir -p "${LUNA_HOME}/runtime"
    if [[ -z "$NPM_BIN" ]]; then
      fail_human "未找到运行环境安装工具" "请重新运行本命令，或检查磁盘空间后重试。"
    fi
    (
      cd "${LUNA_HOME}/runtime"
      [[ -f package.json ]] || printf '{"name":"luna-agent-runtime","private":true}\n' > package.json
      PATH="$(dirname "$NODE_BIN"):$PATH" "$NPM_BIN" install --no-audit --no-fund --silent openmausbot
    ) >>"$LUNA_LOG_FILE" 2>&1 || fail_human "安装助手引擎时网络超时" "请检查网络后重新粘贴这行命令再试一次。"
  fi
  step_line "✓" "2" "助手引擎已装好并自动配通"
fi

# 落盘本机 CLI 快捷命令（luna / luna-pair）
install_cli_files

# [3/4] 手机扫码直连通道与开机保活
if [[ "$EXISTING_ENGINE" -eq 1 ]]; then
  step_line "✓" "3" "手机扫码直连通道已就绪"
else
  step_line "●" "3" "正在开启手机扫码直连通道…"
  OMB_BIN="${LUNA_HOME}/runtime/node_modules/.bin/openmausbot"
  [[ -x "$OMB_BIN" ]] || OMB_BIN="$(command -v openmausbot 2>/dev/null || true)"
  if [[ -n "$OMB_BIN" && "$SKIP_SERVICE" -eq 0 ]]; then
    PATH="$(dirname "$NODE_BIN"):$PATH" "$OMB_BIN" service install >>"$LUNA_LOG_FILE" 2>&1 || true
  fi
  if [[ -n "$OMB_BIN" ]] && ! check_engine_running; then
    nohup env PATH="$(dirname "$NODE_BIN"):$PATH" "$OMB_BIN" serve --lan --port "${LUNA_PORT}" >>"$LUNA_LOG_FILE" 2>&1 &
    for _ in $(seq 1 15); do
      sleep 1
      if check_engine_running; then
        break
      fi
    done
  fi
  if ! check_engine_running; then
    fail_human "电脑端助手引擎未能顺利启动" "请运行 ${LUNA_BIN_DIR}/luna doctor --fix 自动体检并修复。"
  fi
  step_line "✓" "3" "手机扫码直连通道已开启"
fi

# [4/4] 弹出手机配对二维码（自动置顶微页 + 终端二维码兜底）
PAIR_ARGS=(pair --port "${LUNA_PORT}")
[[ "$NO_OPEN" -eq 1 ]] && PAIR_ARGS+=(--no-open)
step_line "●" "4" "正在弹出手机配对二维码…"
exec "$NODE_BIN" "${LUNA_HOME}/cli/luna-setup.mjs" "${PAIR_ARGS[@]}"
