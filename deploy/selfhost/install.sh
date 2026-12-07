#!/usr/bin/env bash
set -euo pipefail

# Luna Agent 私有化服务端一键初始化脚本
# 用法：
#   ./install.sh --domain la.example.com --email you@example.com [--with-caddy]

DOMAIN=""
EMAIL=""
WITH_CADDY=0
BACKEND_PORT=18090
FRONTEND_PORT=13000

while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain) DOMAIN="$2"; shift 2 ;;
    --email) EMAIL="$2"; shift 2 ;;
    --backend-port) BACKEND_PORT="$2"; shift 2 ;;
    --frontend-port) FRONTEND_PORT="$2"; shift 2 ;;
    --with-caddy) WITH_CADDY=1; shift ;;
    -h|--help)
      echo "用法: $0 --domain <域名> [--email <允许登录邮箱>] [--with-caddy] [--backend-port 18090] [--frontend-port 13000]"
      exit 0
      ;;
    *) echo "未知参数: $1" >&2; exit 1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

if ! command -v docker >/dev/null 2>&1; then
  echo "错误：未检测到 docker，请先安装 Docker 和 Docker Compose 插件。" >&2
  exit 1
fi

if [[ -z "$DOMAIN" ]]; then
  read -rp "请输入对外访问域名（例如 la.example.com）: " DOMAIN
fi
DOMAIN="${DOMAIN#https://}"
DOMAIN="${DOMAIN#http://}"
DOMAIN="${DOMAIN%/}"
if [[ -z "$DOMAIN" ]]; then
  echo "错误：域名不能为空。" >&2
  exit 1
fi

if [[ -z "$EMAIL" ]]; then
  read -rp "请输入允许登录的白名单邮箱（留空表示不限制）: " EMAIL || true
fi

PUBLIC_URL="https://${DOMAIN}"

if [[ -f .env ]]; then
  echo "检测到已有 .env，已备份为 .env.bak"
  cp -p .env .env.bak
fi

JWT_SECRET="$(openssl rand -hex 32)"
PG_PASS="$(openssl rand -hex 24)"

cat > .env <<EOF
PUBLIC_DOMAIN=${DOMAIN}
PUBLIC_URL=${PUBLIC_URL}
CORS_ALLOWED_ORIGINS=${PUBLIC_URL}
BACKEND_PORT=${BACKEND_PORT}
FRONTEND_PORT=${FRONTEND_PORT}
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

if [[ "$WITH_CADDY" -eq 1 ]]; then
  [[ -f Caddyfile ]] || cp Caddyfile.example Caddyfile
  docker compose --profile caddy up -d
else
  docker compose up -d
fi

echo "等待后端健康检查通过..."
for _ in $(seq 1 30); do
  if curl -fsS "http://127.0.0.1:${BACKEND_PORT}/health" >/dev/null 2>&1; then
    echo "后端已就绪！"
    break
  fi
  sleep 2
done

curl -fsS "http://127.0.0.1:${BACKEND_PORT}/health" && echo ""

if [[ -x "${SCRIPT_DIR}/bootstrap-key.sh" ]]; then
  echo ""
  echo "正在免邮箱初始化默认工作区与永久访问 Key..."
  BOOT_JSON="$("${SCRIPT_DIR}/bootstrap-key.sh" \
    --email "${EMAIL:-owner@local.invalid}" \
    --server-url "${PUBLIC_URL}" \
    --json 2>/dev/null || true)"
  if [[ -n "$BOOT_JSON" ]] && command -v python3 >/dev/null 2>&1; then
    python3 - "$BOOT_JSON" "${SCRIPT_DIR}/luna.env.generated.json" <<'PY'
import json, sys, datetime
d = json.loads(sys.argv[1])
env = {
    "schemaVersion": 2,
    "profileId": "selfhost",
    "profileName": d.get("workspace_name") or "自建环境",
    "userNickname": "",
    "appDisplayName": "Luna Agent",
    "updatedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "api": {
        "multicaServerURL": d.get("server_url", ""),
        "multicaWorkspaceId": d.get("workspace_id", ""),
        "multicaWorkspaceName": d.get("workspace_name", ""),
        "multicaToken": d.get("token", ""),
        "groupBoardURL": "",
        "groupBoardToken": "",
        "relayWebSocketURL": "",
        "relayBaseURL": "",
        "remoteConfigURL": "",
        "remoteConfigToken": "",
        "announcementURL": "",
    },
    "offices": [{"id": "office-main", "name": "我的办公室", "deviceLabel": "主工作站", "workspaceId": d.get("workspace_id", ""), "appearanceRaw": "studio", "isEnabled": True, "note": ""}],
    "employees": [{"id": "emp-lead", "officeId": "office-main", "name": "主助手", "roleRaw": "lead", "providerSlug": "codex", "modelId": "", "isEnabled": True, "note": "任务协调与拆解"}],
    "customPaths": {"vaultRoot": "", "healthArchiveTool": "", "healthArchiveDir": "", "workbenchFile": "", "recordsFile": ""},
}
with open(sys.argv[2], "w", encoding="utf-8") as f:
    json.dump(env, f, ensure_ascii=False, indent=2)
print("已生成可直接导入 Luna Agent 桌面端的环境文件:", sys.argv[2])
print("  Server URL   :", d.get("server_url", ""))
print("  Workspace ID :", d.get("workspace_id", ""))
PY
    chmod 600 "${SCRIPT_DIR}/luna.env.generated.json"
  fi
fi

cat <<MSG

========================================================
Luna Agent 私有化服务端启动完成（免邮箱登录模式）
========================================================
1. 本机后端地址: http://127.0.0.1:${BACKEND_PORT}
2. 本机前端地址: http://127.0.0.1:${FRONTEND_PORT}
3. 图片与附件存储: Docker 卷 backend_uploads -> ${PUBLIC_URL}/uploads/*
4. 若未使用 --with-caddy，请参考 Nginx 或 Cloudflare Tunnel 模板将 ${DOMAIN} 指向上述端口。
5. 如需重新签发永久主 Key，随时执行：./bootstrap-key.sh
6. 在 Luna Agent 桌面端填入上方 Server URL、Workspace ID 与 API Key 后，
   手机端与电脑端配对连上时，会自动通过加密通道分配手机专属 Key（无需邮箱验证码）。
========================================================
MSG
