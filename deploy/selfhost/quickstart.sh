#!/usr/bin/env bash
set -euo pipefail

# Luna Agent 自托管一体化一键部署脚本（Docker Compose）
# 提示：普通个人 Mac 用户无需 Docker，推荐直接使用根目录 Scripts/install-mac.sh 一行命令扫码直连。
# 一体化组件（全部容器化，宿主机仅需 Docker + Compose v2，无需安装 Node.js）：
#   OpenMausBot 引擎 + Luna Relay + 看板（Backend / Frontend / PostgreSQL）+ 可选 Caddy HTTPS
#
# 用法：
#   1) 家庭服务器 / 局域网 / Tailscale 直连（推荐内网服务器）：
#      ./quickstart.sh --lan
#      ./quickstart.sh --lan --host <服务器IP或内网域名>
#   2) 公网域名 + 自动 HTTPS（Caddy）：
#      ./quickstart.sh --domain la.example.com --email you@example.com --with-caddy
#   3) 本机快速体验（无需域名）：
#      ./quickstart.sh

DOMAIN=""
LAN_MODE=0
LAN_HOST=""
BIND_HOST_OVERRIDE=""
EMAIL=""
WITH_CADDY=0
RESET_ENV=0
REGEN_KEY=0
RUN_PAIR=0
BACKEND_PORT=18090
FRONTEND_PORT=13000
RELAY_PORT=18106
OPENMAUSBOT_PORT=8799
OPENMAUSBOT_VERSION="latest"

usage() {
  cat <<'EOF'
Luna Agent 一键自托管一体化部署（OpenMausBot 引擎 + Luna Relay + 看板 + PostgreSQL）

用法:
  ./quickstart.sh [选项]

部署模式（三选一，默认本机体验）:
  --lan                     家庭服务器 / 局域网 / Tailscale 直连模式（监听 0.0.0.0，免域名反代）
  --host <IP或内网域名>     配合 --lan 使用，显式指定局域网或 Tailscale 访问地址（留空则自动探测）
  --domain <公网域名>       公网域名模式（例如 la.example.com），可配合 --with-caddy 自动签发 HTTPS
  --with-caddy              启用内置 Caddy 自动签发 Let's Encrypt HTTPS 证书（需 80/443 公网可达）

常用选项:
  --email <邮箱>            允许登录看板的白名单邮箱（可选，留空不限制）
  --bind-host <地址>        显式覆盖宿主机端口绑定地址（默认本机/反代模式 127.0.0.1，--lan 模式 0.0.0.0）
  --backend-port <端口>     看板后端映射端口（默认 18090）
  --frontend-port <端口>    看板前端映射端口（默认 13000）
  --relay-port <端口>       Luna Relay 映射端口（默认 18106）
  --engine-port <端口>      OpenMausBot 引擎映射端口（默认 8799）
  --engine-version <版本>   OpenMausBot 官方 npm 包版本（默认 latest）
  --reset-env               备份现有 .env 并重新生成（同步重新生成导出配置）
  --regen-key               重新签发永久主 Key 并覆盖 luna.env.generated.json
  --pair                    容器就绪后直接在终端执行一次 OpenMausBot 配对（不写明文文件）
  -h, --help                显示此帮助信息
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --lan) LAN_MODE=1; shift ;;
    --host) LAN_HOST="${2:-}"; LAN_MODE=1; shift 2 ;;
    --domain) DOMAIN="${2:-}"; shift 2 ;;
    --email) EMAIL="${2:-}"; shift 2 ;;
    --bind-host) BIND_HOST_OVERRIDE="${2:-}"; shift 2 ;;
    --with-caddy) WITH_CADDY=1; shift ;;
    --backend-port) BACKEND_PORT="${2:-}"; shift 2 ;;
    --frontend-port) FRONTEND_PORT="${2:-}"; shift 2 ;;
    --relay-port) RELAY_PORT="${2:-}"; shift 2 ;;
    --engine-port) OPENMAUSBOT_PORT="${2:-}"; shift 2 ;;
    --engine-version) OPENMAUSBOT_VERSION="${2:-}"; shift 2 ;;
    --reset-env) RESET_ENV=1; REGEN_KEY=1; shift ;;
    --regen-key) REGEN_KEY=1; shift ;;
    --pair) RUN_PAIR=1; shift ;;
    # 兼容旧版参数，避免已有脚本调用报错
    --start-engine|--skip-engine) shift ;;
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

detect_lan_ip() {
  local ip=""
  if command -v ip >/dev/null 2>&1; then
    ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"
  fi
  if [[ -z "$ip" ]] && command -v hostname >/dev/null 2>&1; then
    ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  fi
  if [[ -z "$ip" ]] && command -v ipconfig >/dev/null 2>&1; then
    ip="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || true)"
  fi
  printf '%s' "${ip:-127.0.0.1}"
}

echo "==> [1/4] 检查运行环境"
if ! command -v docker >/dev/null 2>&1; then
  echo "错误：未检测到 docker。请先安装 Docker Engine / Docker Desktop。" >&2
  echo "Linux/Ubuntu 一键安装参考：curl -fsSL https://get.docker.com | sh" >&2
  exit 1
fi
if ! docker compose version >/dev/null 2>&1; then
  echo "错误：未检测到 docker compose 插件（v2）。请先安装 docker-compose-plugin。" >&2
  exit 1
fi
echo "    Docker 与 Docker Compose v2 已就绪（OpenMausBot 已内置于容器，无需宿主机安装 Node.js）。"

DOMAIN="${DOMAIN#https://}"
DOMAIN="${DOMAIN#http://}"
DOMAIN="${DOMAIN%/}"
LAN_HOST="${LAN_HOST#https://}"
LAN_HOST="${LAN_HOST#http://}"
LAN_HOST="${LAN_HOST%/}"

MODE="local"
if [[ -n "$DOMAIN" && "$DOMAIN" != "localhost" && "$DOMAIN" != "127.0.0.1" ]]; then
  MODE="domain"
  BIND_HOST="${BIND_HOST_OVERRIDE:-127.0.0.1}"
  PUBLIC_URL="https://${DOMAIN}"
  CORS_ALLOWED_ORIGINS="${PUBLIC_URL}"
  RELAY_PROXY_MODE=1
elif [[ "$LAN_MODE" -eq 1 ]]; then
  MODE="lan"
  [[ -n "$LAN_HOST" ]] || LAN_HOST="$(detect_lan_ip)"
  DOMAIN="$LAN_HOST"
  BIND_HOST="${BIND_HOST_OVERRIDE:-0.0.0.0}"
  PUBLIC_URL="http://${LAN_HOST}:${FRONTEND_PORT}"
  CORS_ALLOWED_ORIGINS="${PUBLIC_URL},http://127.0.0.1:${FRONTEND_PORT}"
  RELAY_PROXY_MODE=0
  if [[ "$WITH_CADDY" -eq 1 ]]; then
    echo "提示：家庭服务器 / 局域网直连模式（--lan）无需自动 HTTPS，已跳过 --with-caddy。"
    WITH_CADDY=0
  fi
else
  MODE="local"
  DOMAIN="localhost"
  BIND_HOST="${BIND_HOST_OVERRIDE:-127.0.0.1}"
  PUBLIC_URL="http://127.0.0.1:${FRONTEND_PORT}"
  CORS_ALLOWED_ORIGINS="${PUBLIC_URL}"
  RELAY_PROXY_MODE=0
  if [[ "$WITH_CADDY" -eq 1 ]]; then
    echo "提示：本机模式（localhost）无需自动 HTTPS，已跳过 --with-caddy。"
    WITH_CADDY=0
  fi
fi

echo "==> [2/4] 生成或校验 .env 配置（模式: ${MODE}）"
if [[ -f .env && "$RESET_ENV" -eq 0 ]]; then
  echo "    检测到已有 .env，将保留现有配置（如需重置请加 --reset-env）。"
  set -a
  # shellcheck disable=SC1091
  source .env
  set +a
  DOMAIN="${PUBLIC_DOMAIN:-$DOMAIN}"
  BIND_HOST="${BIND_HOST:-127.0.0.1}"
  BACKEND_PORT="${BACKEND_PORT:-18090}"
  FRONTEND_PORT="${FRONTEND_PORT:-13000}"
  RELAY_PORT="${RELAY_PORT:-18106}"
  OPENMAUSBOT_PORT="${OPENMAUSBOT_PORT:-8799}"
  OPENMAUSBOT_VERSION="${OPENMAUSBOT_VERSION:-latest}"
  RELAY_CONFIG_TOKEN="${RELAY_CONFIG_TOKEN:-}"
  PUBLIC_URL="${PUBLIC_URL:-http://127.0.0.1:${FRONTEND_PORT}}"
  if [[ "$PUBLIC_URL" == https://* ]]; then
    MODE="domain"
  elif [[ "$BIND_HOST" == "0.0.0.0" || ( "$DOMAIN" != "localhost" && "$DOMAIN" != "127.0.0.1" ) ]]; then
    MODE="lan"
    LAN_HOST="$DOMAIN"
  else
    MODE="local"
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
CORS_ALLOWED_ORIGINS=${CORS_ALLOWED_ORIGINS}
BIND_HOST=${BIND_HOST}
BACKEND_PORT=${BACKEND_PORT}
FRONTEND_PORT=${FRONTEND_PORT}
RELAY_PORT=${RELAY_PORT}
OPENMAUSBOT_PORT=${OPENMAUSBOT_PORT}
OPENMAUSBOT_VERSION=${OPENMAUSBOT_VERSION}
OMB_PUBLIC_URL=
OMB_OPENAI_API_KEY=
OMB_ANTHROPIC_API_KEY=
OMB_GEMINI_API_KEY=
OMB_OPENROUTER_API_KEY=
OPENAI_COMPAT_URL=
OPENAI_COMPAT_API_KEY=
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
  echo "    已生成 .env（权限 600，监听地址: ${BIND_HOST}）。"
fi

echo "==> [3/4] 构建并启动全套服务（PostgreSQL + 看板前后端 + Luna Relay + OpenMausBot）"
if [[ "$WITH_CADDY" -eq 1 ]]; then
  [[ -f Caddyfile ]] || cp Caddyfile.example Caddyfile
  docker compose --profile caddy up -d --build
else
  docker compose up -d --build
fi

HEALTH_HOST="127.0.0.1"
if [[ -n "$BIND_HOST" && "$BIND_HOST" != "0.0.0.0" && "$BIND_HOST" != "::" && "$BIND_HOST" != "[::]" ]]; then
  HEALTH_HOST="$BIND_HOST"
fi
HEALTH_URL_HOST="$HEALTH_HOST"
if [[ "$HEALTH_URL_HOST" == *:* && "$HEALTH_URL_HOST" != \[*\] ]]; then
  HEALTH_URL_HOST="[${HEALTH_URL_HOST}]"
fi

echo "    等待看板后端健康检查（${HEALTH_HOST}:${BACKEND_PORT}/health）..."
BACKEND_READY=0
for _ in $(seq 1 30); do
  if curl -fsS --max-time 2 "http://${HEALTH_URL_HOST}:${BACKEND_PORT}/health" >/dev/null 2>&1; then
    BACKEND_READY=1
    break
  fi
  sleep 2
done

echo "    等待 Luna Relay 健康检查（${HEALTH_HOST}:${RELAY_PORT}/pi-link/health）..."
RELAY_READY=0
for _ in $(seq 1 20); do
  if curl -fsS --max-time 2 "http://${HEALTH_URL_HOST}:${RELAY_PORT}/pi-link/health" >/dev/null 2>&1; then
    RELAY_READY=1
    break
  fi
  sleep 1
done

echo "    等待 OpenMausBot 引擎健康检查（${HEALTH_HOST}:${OPENMAUSBOT_PORT}/api/health）..."
ENGINE_READY=0
for _ in $(seq 1 30); do
  if curl -fsS --max-time 2 "http://${HEALTH_URL_HOST}:${OPENMAUSBOT_PORT}/api/health" >/dev/null 2>&1; then
    ENGINE_READY=1
    break
  fi
  sleep 2
done

[[ "$BACKEND_READY" -eq 1 ]] && echo "    [OK] 看板后端已就绪" || echo "    [WARN] 看板后端尚未响应，请稍后执行 docker compose logs backend 查看"
[[ "$RELAY_READY" -eq 1 ]] && echo "    [OK] Luna Relay 已就绪" || echo "    [WARN] Luna Relay 尚未响应，请稍后执行 docker compose logs relay 查看"
[[ "$ENGINE_READY" -eq 1 ]] && echo "    [OK] OpenMausBot 引擎已就绪" || echo "    [WARN] OpenMausBot 引擎尚未响应，请稍后执行 docker compose logs openmausbot 查看"

if [[ "$MODE" == "domain" ]]; then
  RELAY_WS_URL="wss://${DOMAIN}/pi-link/v1"
  RELAY_HTTP_URL="https://${DOMAIN}"
  BOARD_URL="https://${DOMAIN}"
  ENGINE_URL="${OMB_PUBLIC_URL:-}"
  ENDPOINT_KIND="public"
elif [[ "$MODE" == "lan" ]]; then
  RELAY_WS_URL="ws://${DOMAIN}:${RELAY_PORT}/pi-link/v1"
  RELAY_HTTP_URL="http://${DOMAIN}:${RELAY_PORT}"
  BOARD_URL="http://${DOMAIN}:${FRONTEND_PORT}"
  ENGINE_URL="http://${DOMAIN}:${OPENMAUSBOT_PORT}"
  ENDPOINT_KIND="lan"
else
  RELAY_WS_URL="ws://127.0.0.1:${RELAY_PORT}/pi-link/v1"
  RELAY_HTTP_URL="http://127.0.0.1:${RELAY_PORT}"
  BOARD_URL="http://127.0.0.1:${FRONTEND_PORT}"
  ENGINE_URL="http://127.0.0.1:${OPENMAUSBOT_PORT}"
  ENDPOINT_KIND="lan"
fi

echo "==> [4/4] 签发永久主 Key 并导出 Luna Agent 配置文件"
ENV_JSON_PATH="${SCRIPT_DIR}/luna.env.generated.json"
KEY_EXPORTED=0
WS_ID_DISPLAY=""
if [[ "$BACKEND_READY" -eq 1 && -x "${SCRIPT_DIR}/bootstrap-key.sh" ]]; then
  if [[ "$REGEN_KEY" -eq 1 || ! -f "$ENV_JSON_PATH" ]]; then
    BOOT_JSON="$("${SCRIPT_DIR}/bootstrap-key.sh" \
      --email "${EMAIL:-owner@local.invalid}" \
      --server-url "${BOARD_URL}" \
      --json 2>/dev/null || true)"
    if [[ -n "$BOOT_JSON" ]] && command -v python3 >/dev/null 2>&1; then
      WS_ID_DISPLAY="$(python3 - "$BOOT_JSON" "$ENV_JSON_PATH" "$RELAY_WS_URL" "$RELAY_HTTP_URL" "${RELAY_CONFIG_TOKEN:-}" "$ENGINE_URL" "$ENDPOINT_KIND" <<'PY'
import datetime, json, sys

d = json.loads(sys.argv[1])
out_path, relay_ws, relay_http, relay_cfg_token, engine_url, endpoint_kind = sys.argv[2:8]
now_iso = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

master_key = (d.get("token") or "").strip()
workspace_id = (d.get("workspace_id") or "").strip()
workspace_name = (d.get("workspace_name") or "自建环境").strip()
workspace_slug = (d.get("workspace_slug") or "default").strip()
server_url = (d.get("server_url") or "").strip()

if not master_key:
    raise SystemExit("bootstrap-key 未返回 masterKey")

maus_bot_endpoints = []
if engine_url:
    maus_bot_endpoints.append({
        "kind": endpoint_kind,
        "url": engine_url,
        "priority": 10 if endpoint_kind == "lan" else 50,
    })

# Schema v4（严格对齐 Sources/Core/Config/LunaConfigModels.swift）：
# - api.deploymentMode = "private-deployment"
# - api.e2eeRelayURL 位于 api 对象内（WebSocket 盲转发地址）
# - api.relayBaseURL 专指快模型 LLM 中转站，留空严禁写入 WebSocket Relay 地址
# - 公网模式未设置 OMB_PUBLIC_URL 时不写入无效的 http:// 公网 mausBotEndpoints
# - selfhostBoard 完整保留看板永久主 Key（masterKey）与工作区信息，App 导入时自动兼容忽略多余顶层键
env = {
    "schemaVersion": 4,
    "profileId": "selfhost",
    "profileName": workspace_name,
    "userNickname": "",
    "appDisplayName": "Luna Agent",
    "updatedAt": now_iso,
    "api": {
        "deploymentMode": "private-deployment",
        "mausBotURL": engine_url,
        "mausBotToken": "",
        "mausBotEndpoints": maus_bot_endpoints,
        "relayBaseURL": "",
        "relayAPIKey": "",
        "relayAPIFormat": "openai",
        "e2eeRelayURL": relay_ws,
        "remoteConfigURL": relay_http if relay_cfg_token else "",
        "remoteConfigToken": relay_cfg_token,
        "announcementURL": "",
        "serverEnvironmentId": workspace_id,
    },
    "selfhostBoard": {
        "serverURL": server_url,
        "workspaceId": workspace_id,
        "workspaceName": workspace_name,
        "workspaceSlug": workspace_slug,
        "masterKey": master_key,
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
print(workspace_id)
PY
)"
      chmod 600 "$ENV_JSON_PATH"
      KEY_EXPORTED=1
      echo "    [OK] 已导出完整配置文件（含永久主 Key）：deploy/selfhost/luna.env.generated.json（权限 600）"
    else
      echo "    [WARN] 未能生成导出配置（请确认 python3 已安装，或手动运行 ./bootstrap-key.sh）。"
    fi
  else
    echo "    检测到已有 luna.env.generated.json，已保留（如需重新签发主 Key 请加 --regen-key）。"
  fi
fi

ENGINE_STATUS="启动中（请检查 docker compose logs openmausbot）"
[[ "$ENGINE_READY" -eq 1 ]] && ENGINE_STATUS="运行中（Docker 容器，数据卷 openmausbot_data）"
ENGINE_URL_DISPLAY="${ENGINE_URL:-http://${HEALTH_URL_HOST}:${OPENMAUSBOT_PORT}（仅本机监听；公网接入请在 .env 设置 OMB_PUBLIC_URL 后重跑 ./quickstart.sh --regen-key）}"

cat <<MSG

================================================================
Luna Agent 自托管一体化状态汇总（模式: ${MODE}，绑定: ${BIND_HOST}）
================================================================
1. OpenMausBot 引擎: ${ENGINE_URL_DISPLAY}
   - 运行状态      : ${ENGINE_STATUS}
   - 首次配对登录  : Docker 桥接下首次打开网页会要求配对，请运行以下命令获取一次性配对码（勿落盘）：
                     docker compose exec openmausbot openmausbot pair
2. 看板 Web 地址   : ${BOARD_URL}
3. 看板后端地址    : http://${HEALTH_URL_HOST}:${BACKEND_PORT}  (健康检查: /health)
4. Luna Relay 地址 : ${RELAY_WS_URL}
5. 配置文件与主 Key: deploy/selfhost/luna.env.generated.json (权限 600，请勿提交 Git)
   - 如需在终端查看永久主 Key，可运行：
     python3 -c 'import json; d=json.load(open("luna.env.generated.json")); print(d["selfhostBoard"]["masterKey"])'
   - 如需随时重新签发主 Key：./bootstrap-key.sh --server-url "${BOARD_URL}"

[下一步：在 Luna Agent App（iOS / macOS）连接]
- 首次打开 OpenMausBot 网页前，先执行：docker compose exec openmausbot openmausbot pair（获取一次性配对码）
- 登录 OpenMausBot 网页完成 AI 模型账号登录或填入 API Key
- 打开 Luna Agent → 选择「私有化部署」（或在 设置 → 服务与接口 切换）
- 直接导入 luna.env.generated.json，或手动填入上方 OpenMausBot 引擎与 Relay 地址
================================================================
MSG

if [[ "$RUN_PAIR" -eq 1 && "$ENGINE_READY" -eq 1 ]]; then
  echo ""
  echo "==> 正在获取 OpenMausBot 一次性配对码（仅终端输出，不写入文件）..."
  docker compose exec openmausbot openmausbot pair || true
fi
