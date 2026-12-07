#!/usr/bin/env bash
set -euo pipefail

# Luna Agent 自托管三件套引导脚本（进阶 / 服务器 Docker 部署）
# 提示：普通个人 Mac 用户无需 Docker，推荐直接使用根目录 Scripts/install-mac.sh 一行命令扫码直连。
# 组件：OpenMausBot AI 引擎（官方 npm 包，Apache-2.0）+ Luna Relay + 看板（Backend/Frontend/PostgreSQL）
#
# 用法：
#   本机快速体验（无需域名）：
#     ./quickstart.sh
#   公网域名 + 自动 HTTPS（Caddy）：
#     ./quickstart.sh --domain la.example.com --email you@example.com --with-caddy
#   自动启动容器后顺便在前台拉起 OpenMausBot 引擎：
#     ./quickstart.sh --start-engine

DOMAIN=""
EMAIL=""
WITH_CADDY=0
START_ENGINE=0
SKIP_ENGINE=0
RESET_ENV=0
BACKEND_PORT=18090
FRONTEND_PORT=13000
RELAY_PORT=18106
OPENMAUSBOT_PORT=8799

usage() {
  cat <<'EOF'
Luna Agent 一键自托管三件套（OpenMausBot + Luna Relay + 看板）

用法:
  ./quickstart.sh [选项]

选项:
  --domain <域名>         公网访问域名（例如 la.example.com）；留空则默认本机体验模式
  --email <邮箱>          允许登录看板的白名单邮箱（可选，留空不限制）
  --with-caddy            启用内置 Caddy 自动签发 Let's Encrypt HTTPS 证书（需 80/443 公网可达）
  --backend-port <端口>   看板后端本机映射端口（默认 18090）
  --frontend-port <端口>  看板前端本机映射端口（默认 13000）
  --relay-port <端口>     Luna Relay 本机映射端口（默认 18106）
  --engine-port <端口>    OpenMausBot 引擎监听端口（默认 8799）
  --start-engine          容器就绪后自动通过官方 CLI（openmausbot / npx）启动 AI 引擎
  --skip-engine           跳过 OpenMausBot 引擎环境检查与启动提示
  --reset-env             备份现有 .env 并重新生成
  -h, --help              显示此帮助信息
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain) DOMAIN="${2:-}"; shift 2 ;;
    --email) EMAIL="${2:-}"; shift 2 ;;
    --with-caddy) WITH_CADDY=1; shift ;;
    --backend-port) BACKEND_PORT="${2:-}"; shift 2 ;;
    --frontend-port) FRONTEND_PORT="${2:-}"; shift 2 ;;
    --relay-port) RELAY_PORT="${2:-}"; shift 2 ;;
    --engine-port) OPENMAUSBOT_PORT="${2:-}"; shift 2 ;;
    --start-engine) START_ENGINE=1; shift ;;
    --skip-engine) SKIP_ENGINE=1; shift ;;
    --reset-env) RESET_ENV=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "错误：未知参数 $1（可用 --help 查看用法）" >&2; exit 1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

rand_hex() {
  local bytes="${1:-32}"
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex "$bytes"
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c "import secrets; print(secrets.token_hex(${bytes}))"
  else
    LC_ALL=C tr -dc 'a-f0-9' </dev/urandom | head -c "$((bytes * 2))"
  fi
}

check_port_open() {
  local port="$1"
  if command -v curl >/dev/null 2>&1; then
    curl -fsS --max-time 2 "http://127.0.0.1:${port}/" >/dev/null 2>&1 && return 0
  fi
  if command -v nc >/dev/null 2>&1; then
    nc -z 127.0.0.1 "$port" >/dev/null 2>&1 && return 0
  fi
  return 1
}

echo "==> [1/4] 检查运行环境"
if ! command -v docker >/dev/null 2>&1; then
  echo "错误：未检测到 docker。请先安装 Docker Desktop 或 Docker Engine。" >&2
  exit 1
fi
if ! docker compose version >/dev/null 2>&1; then
  echo "错误：未检测到 docker compose 插件（v2）。请先升级或安装 docker-compose-plugin。" >&2
  exit 1
fi
echo "    Docker 与 Docker Compose 已就绪。"

DOMAIN="${DOMAIN#https://}"
DOMAIN="${DOMAIN#http://}"
DOMAIN="${DOMAIN%/}"

IS_LOCAL_MODE=0
if [[ -z "$DOMAIN" || "$DOMAIN" == "localhost" || "$DOMAIN" == "127.0.0.1" ]]; then
  IS_LOCAL_MODE=1
  DOMAIN="localhost"
  PUBLIC_URL="http://127.0.0.1:${FRONTEND_PORT}"
  RELAY_PROXY_MODE=0
  if [[ "$WITH_CADDY" -eq 1 ]]; then
    echo "提示：本机模式（localhost）无需自动 HTTPS，已跳过 --with-caddy。"
    WITH_CADDY=0
  fi
else
  PUBLIC_URL="https://${DOMAIN}"
  RELAY_PROXY_MODE=1
fi

echo "==> [2/4] 生成或校验 .env 配置"
if [[ -f .env && "$RESET_ENV" -eq 0 ]]; then
  echo "    检测到已有 .env，将保留现有配置（如需重置请加 --reset-env）。"
  # 仅安全读取基础展示字段，不回显密钥
  set -a
  # shellcheck disable=SC1091
  source .env
  set +a
  DOMAIN="${PUBLIC_DOMAIN:-$DOMAIN}"
  PUBLIC_URL="${PUBLIC_URL:-http://127.0.0.1:${FRONTEND_PORT}}"
  BACKEND_PORT="${BACKEND_PORT:-18090}"
  FRONTEND_PORT="${FRONTEND_PORT:-13000}"
  RELAY_PORT="${RELAY_PORT:-18106}"
  OPENMAUSBOT_PORT="${OPENMAUSBOT_PORT:-8799}"
  if [[ "$DOMAIN" == "localhost" || "$DOMAIN" == "127.0.0.1" ]]; then
    IS_LOCAL_MODE=1
  else
    IS_LOCAL_MODE=0
  fi
else
  if [[ -f .env ]]; then
    cp -p .env .env.bak
    echo "    已备份旧配置到 .env.bak"
  fi
  JWT_SECRET="$(rand_hex 32)"
  PG_PASS="$(rand_hex 24)"
  RELAY_CONFIG_TOKEN="$(rand_hex 24)"
  cat > .env <<EOF
PUBLIC_DOMAIN=${DOMAIN}
PUBLIC_URL=${PUBLIC_URL}
CORS_ALLOWED_ORIGINS=${PUBLIC_URL}
BACKEND_PORT=${BACKEND_PORT}
FRONTEND_PORT=${FRONTEND_PORT}
RELAY_PORT=${RELAY_PORT}
OPENMAUSBOT_PORT=${OPENMAUSBOT_PORT}
RELAY_PROXY_MODE=${RELAY_PROXY_MODE}
RELAY_CONFIG_TOKEN=${RELAY_CONFIG_TOKEN}
JWT_SECRET=${JWT_SECRET}
POSTGRES_DB=multica
POSTGRES_USER=multica
POSTGRES_PASSWORD=${PG_PASS}
ALLOW_SIGNUP=true
ALLOWED_EMAILS=${EMAIL}
ALLOWED_EMAIL_DOMAINS=
LOCAL_UPLOAD_DIR=/app/data/uploads
LOCAL_UPLOAD_BASE_URL=${PUBLIC_URL}
ATTACHMENT_DOWNLOAD_MODE=auto
ATTACHMENT_DOWNLOAD_URL_TTL=30m
S3_BUCKET=
S3_REGION=us-west-2
AWS_ENDPOINT_URL=
S3_USE_PATH_STYLE=
AWS_ACCESS_KEY_ID=
AWS_SECRET_ACCESS_KEY=
SMTP_HOST=
SMTP_PORT=587
SMTP_USERNAME=
SMTP_PASSWORD=
SMTP_FROM_EMAIL=
SMTP_TLS=
SMTP_TLS_INSECURE=false
RESEND_API_KEY=
RESEND_FROM_EMAIL=
MULTICA_DEV_VERIFICATION_CODE=
EOF
  chmod 600 .env
  echo "    已生成 .env（权限 600）。"
fi

echo "==> [3/4] 构建并启动 Luna Relay 与看板服务"
if [[ "$WITH_CADDY" -eq 1 ]]; then
  [[ -f Caddyfile ]] || cp Caddyfile.example Caddyfile
  docker compose --profile caddy up -d --build
else
  docker compose up -d --build
fi

echo "    等待看板后端健康检查（127.0.0.1:${BACKEND_PORT}/health）..."
BACKEND_READY=0
for _ in $(seq 1 30); do
  if curl -fsS --max-time 2 "http://127.0.0.1:${BACKEND_PORT}/health" >/dev/null 2>&1; then
    BACKEND_READY=1
    break
  fi
  sleep 2
done

echo "    等待 Luna Relay 健康检查（127.0.0.1:${RELAY_PORT}/pi-link/health）..."
RELAY_READY=0
for _ in $(seq 1 20); do
  if curl -fsS --max-time 2 "http://127.0.0.1:${RELAY_PORT}/pi-link/health" >/dev/null 2>&1; then
    RELAY_READY=1
    break
  fi
  sleep 1
done

[[ "$BACKEND_READY" -eq 1 ]] && echo "    [OK] 看板后端已就绪" || echo "    [WARN] 看板后端尚未响应，请稍后执行 docker compose logs backend 查看"
[[ "$RELAY_READY" -eq 1 ]] && echo "    [OK] Luna Relay 已就绪" || echo "    [WARN] Luna Relay 尚未响应，请稍后执行 docker compose logs relay 查看"

if [[ "$IS_LOCAL_MODE" -eq 1 ]]; then
  RELAY_WS_URL="ws://127.0.0.1:${RELAY_PORT}/pi-link/v1"
  RELAY_HTTP_URL="http://127.0.0.1:${RELAY_PORT}"
  BOARD_URL="http://127.0.0.1:${FRONTEND_PORT}"
else
  RELAY_WS_URL="wss://${DOMAIN}/pi-link/v1"
  RELAY_HTTP_URL="https://${DOMAIN}"
  BOARD_URL="https://${DOMAIN}"
fi
ENGINE_URL="http://127.0.0.1:${OPENMAUSBOT_PORT}"

if [[ "$BACKEND_READY" -eq 1 && -x "${SCRIPT_DIR}/bootstrap-key.sh" && ! -f "${SCRIPT_DIR}/luna.env.generated.json" ]]; then
  BOOT_JSON="$("${SCRIPT_DIR}/bootstrap-key.sh" \
    --email "${EMAIL:-owner@local.invalid}" \
    --server-url "${BOARD_URL}" \
    --json 2>/dev/null || true)"
  if [[ -n "$BOOT_JSON" ]] && command -v python3 >/dev/null 2>&1; then
    python3 - "$BOOT_JSON" "${SCRIPT_DIR}/luna.env.generated.json" "$RELAY_WS_URL" "$ENGINE_URL" <<'PY'
import datetime, json, sys
d = json.loads(sys.argv[1])
out_path, relay_ws, engine_url = sys.argv[2:5]
now_iso = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
# Schema v4（严格对齐 LunaConfigModels.swift）：
# - api.relayBaseURL 专指直连快模型 LLM 中转站，留空严禁写入 WebSocket Relay 地址
# - e2eeRelayURL 单独记录自托管盲转发 WebSocket 中继地址，彻底消除字段撞车
env = {
    "schemaVersion": 4,
    "profileId": "selfhost",
    "profileName": d.get("workspace_name") or "自建环境",
    "userNickname": "",
    "appDisplayName": "Luna Agent",
    "updatedAt": now_iso,
    "e2eeRelayURL": relay_ws,
    "api": {
        "mausBotURL": engine_url,
        "mausBotToken": "",
        "relayBaseURL": "",
        "relayAPIKey": "",
        "relayAPIFormat": "openai",
        "remoteConfigURL": "",
        "remoteConfigToken": "",
        "announcementURL": "",
    },
    "offices": [
        {
            "id": "office-main",
            "name": "我的办公室",
            "deviceLabel": "主工作站",
            "appearanceRaw": "studio",
            "isEnabled": True,
            "note": "",
        }
    ],
    "customPaths": {
        "vaultRoot": "",
        "knowledgeDirs": [],
        "projectDirs": [],
        "healthArchiveTool": "",
        "healthArchiveDir": "",
        "workbenchFile": "",
        "recordsFile": "",
    },
    "agentCatalog": {
        "customAgents": [],
        "customModelsByInstance": {},
        "updatedAt": now_iso,
    },
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(env, f, ensure_ascii=False, indent=2)
PY
    chmod 600 "${SCRIPT_DIR}/luna.env.generated.json"
    echo "    已生成 Schema v4 环境文件：deploy/selfhost/luna.env.generated.json（权限 600）"
  fi
fi

ENGINE_STATUS="未启动"
ENGINE_CMD="npx -y openmausbot --port ${OPENMAUSBOT_PORT}"
if [[ "$SKIP_ENGINE" -eq 0 ]]; then
  echo "==> [4/4] 检查 OpenMausBot AI 引擎（上游 Apache-2.0，独立官方包）"
  if check_port_open "$OPENMAUSBOT_PORT"; then
    ENGINE_STATUS="运行中（${ENGINE_URL}）"
    echo "    [OK] 检测到 OpenMausBot 引擎已在 127.0.0.1:${OPENMAUSBOT_PORT} 运行。"
  else
    NODE_MAJOR=0
    if command -v node >/dev/null 2>&1; then
      NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
    fi
    if command -v openmausbot >/dev/null 2>&1; then
      ENGINE_CMD="openmausbot --port ${OPENMAUSBOT_PORT}"
      echo "    已检测到全局 openmausbot CLI。"
    elif [[ "$NODE_MAJOR" -ge 24 ]] && command -v npx >/dev/null 2>&1; then
      ENGINE_CMD="npx -y openmausbot --port ${OPENMAUSBOT_PORT}"
      echo "    已检测到 Node.js v${NODE_MAJOR}，可通过 npx 直接拉起官方 openmausbot 包。"
    else
      echo "    [提示] OpenMausBot 官方 CLI 需要 Node.js >= 24（当前检测到：v${NODE_MAJOR}）。"
      echo "           安装 Node 24+ 后执行：npm install -g openmausbot && openmausbot"
    fi
  fi
fi

cat <<MSG

================================================================
Luna Agent 自托管三件套状态汇总
================================================================
1. 看板 Web 地址   : ${BOARD_URL}
2. 看板后端本机端口: http://127.0.0.1:${BACKEND_PORT}  (健康检查: /health)
3. Luna Relay 地址 : ${RELAY_WS_URL}  (健康检查: ${RELAY_HTTP_URL}/pi-link/health)
4. AI 引擎状态     : ${ENGINE_STATUS}
   - 上游项目      : openmausbot (Apache-2.0, https://github.com/milind-soni/OpenMausBot)
   - 启动命令      : ${ENGINE_CMD}
   - 引擎本机地址  : ${ENGINE_URL}

[Luna Agent App（macOS / iOS）填入或配对步骤]
- 桌面端（设置 → 连接配置）：
  * 服务器 / 看板地址 : ${BOARD_URL}
  * Relay 中继地址    : ${RELAY_WS_URL}
  * OpenMausBot 引擎  : ${ENGINE_URL}
  （如已生成 luna.env.generated.json，可在桌面端直接导入）
- 手机端（iOS / watchOS）：
  推荐在 Mac 上运行 ../../Scripts/luna-setup.mjs pair 签发 5 分钟一次性安全二维码，手机端 Luna Agent 扫码即可 3 秒直连。
================================================================
MSG

if [[ "$START_ENGINE" -eq 1 && "$SKIP_ENGINE" -eq 0 ]]; then
  if check_port_open "$OPENMAUSBOT_PORT"; then
    echo "OpenMausBot 引擎已在运行，无需重复启动。"
  elif command -v openmausbot >/dev/null 2>&1; then
    echo "正在通过官方 openmausbot CLI 启动 AI 引擎（按 Ctrl-C 停止）..."
    exec openmausbot --port "${OPENMAUSBOT_PORT}"
  elif command -v npx >/dev/null 2>&1; then
    echo "正在通过 npx 拉起官方 openmausbot（按 Ctrl-C 停止）..."
    exec npx -y openmausbot --port "${OPENMAUSBOT_PORT}"
  else
    echo "错误：未找到 openmausbot 或 npx，请先安装 Node.js 24+。" >&2
    exit 1
  fi
fi
