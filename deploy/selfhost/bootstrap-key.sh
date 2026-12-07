#!/usr/bin/env bash
set -euo pipefail

# 免邮箱初始化脚本：在私有化部署的 PostgreSQL 中幂等创建默认用户、工作区与永久访问 Key（mul_...）。
# 适用场景：私有化部署后无需配置 SMTP、无需邮箱验证码登录，直接生成主 Key 给 Luna Agent 桌面端，
# 手机端连上桌面端后会自动通过加密配对通道分配专属子 Key。

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${ENV_FILE:-$SCRIPT_DIR/.env}"
if [ -f "$ENV_FILE" ]; then
  set -a
  # shellcheck disable=SC1090
  source "$ENV_FILE"
  set +a
fi

OWNER_EMAIL="${LUNA_OWNER_EMAIL:-owner@local.invalid}"
OWNER_NAME="${LUNA_OWNER_NAME:-Owner}"
WS_NAME="${LUNA_WORKSPACE_NAME:-default}"
WS_SLUG="${LUNA_WORKSPACE_SLUG:-default}"
TOKEN_NAME="${LUNA_TOKEN_NAME:-Luna Desktop Master Key}"
JSON_OUT=0
PG_CONTAINER="${LUNA_PG_CONTAINER:-}"
PG_USER="${POSTGRES_USER:-multica}"
PG_DB="${POSTGRES_DB:-multica}"
SERVER_URL="${PUBLIC_URL:-${MULTICA_PUBLIC_URL:-${LOCAL_UPLOAD_BASE_URL:-http://localhost:8080}}}"

while [ $# -gt 0 ]; do
  case "$1" in
    --email) OWNER_EMAIL="$2"; shift 2 ;;
    --owner-name) OWNER_NAME="$2"; shift 2 ;;
    --workspace) WS_NAME="$2"; shift 2 ;;
    --slug) WS_SLUG="$2"; shift 2 ;;
    --token-name) TOKEN_NAME="$2"; shift 2 ;;
    --server-url) SERVER_URL="$2"; shift 2 ;;
    --pg-container) PG_CONTAINER="$2"; shift 2 ;;
    --json) JSON_OUT=1; shift ;;
    -h|--help)
      cat <<'EOF'
用法: ./bootstrap-key.sh [选项]
  --email <邮箱标识>        默认 owner@local.invalid（仅作内部账号标识，不会发邮件）
  --owner-name <用户名>     默认 Owner
  --workspace <工作区名>    默认 default
  --slug <工作区slug>       默认 default
  --token-name <Key名称>    默认 "Luna Desktop Master Key"
  --server-url <服务地址>   默认取 .env 中的 PUBLIC_URL
  --pg-container <容器名>   自动检测运行中的 postgres 容器
  --json                    以单行 JSON 输出（适合脚本捕获）
EOF
      exit 0
      ;;
    *) echo "未知参数: $1" >&2; exit 1 ;;
  esac
done

if [ -z "$PG_CONTAINER" ]; then
  PG_CONTAINER="$(docker compose -f "$SCRIPT_DIR/docker-compose.yml" ps -q postgres 2>/dev/null | head -n 1 || true)"
fi
if [ -z "$PG_CONTAINER" ]; then
  PG_CONTAINER="$(docker ps --format '{{.Names}}' | grep -E 'postgres|multica.*db' | head -n 1 || true)"
fi
if [ -z "$PG_CONTAINER" ]; then
  echo "未找到运行中的 PostgreSQL 容器，请先启动 docker compose 或通过 --pg-container 指定。" >&2
  exit 1
fi

rand_hex() {
  local bytes="${1:-20}"
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex "$bytes"
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c "import secrets; print(secrets.token_hex(${bytes}))"
  else
    LC_ALL=C tr -dc 'a-f0-9' </dev/urandom | head -c "$((bytes * 2))"
  fi
}

sha256_hex() {
  if command -v sha256sum >/dev/null 2>&1; then
    printf '%s' "$1" | sha256sum | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    printf '%s' "$1" | shasum -a 256 | awk '{print $1}'
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.argv[1].encode("utf-8")).hexdigest())' "$1"
  else
    printf '%s' "$1" | openssl dgst -sha256 | awk '{print $NF}'
  fi
}

RAW_HEX="$(rand_hex 20)"
RAW_TOKEN="mul_${RAW_HEX}"
TOKEN_PREFIX="${RAW_TOKEN:0:12}"
TOKEN_HASH="$(sha256_hex "$RAW_TOKEN")"

sql_escape() {
  printf '%s' "$1" | sed "s/'/''/g"
}

E_EMAIL="$(sql_escape "$OWNER_EMAIL")"
E_ONAME="$(sql_escape "$OWNER_NAME")"
E_WNAME="$(sql_escape "$WS_NAME")"
E_WSLAG="$(sql_escape "$WS_SLUG")"
E_TNAME="$(sql_escape "$TOKEN_NAME")"

SQL_RESULT="$(docker exec -i "$PG_CONTAINER" psql -U "$PG_USER" -d "$PG_DB" -t -A -F '|' -v ON_ERROR_STOP=1 <<SQL
WITH upserted_user AS (
  INSERT INTO "user" (name, email, onboarded_at)
  VALUES ('${E_ONAME}', '${E_EMAIL}', now())
  ON CONFLICT (email) DO UPDATE SET updated_at = now()
  RETURNING id
),
upserted_ws AS (
  INSERT INTO workspace (name, slug, issue_prefix)
  VALUES ('${E_WNAME}', '${E_WSLAG}', 'LA')
  ON CONFLICT (slug) DO UPDATE SET name = EXCLUDED.name, updated_at = now()
  RETURNING id, name, slug
),
upserted_member AS (
  INSERT INTO member (workspace_id, user_id, role)
  SELECT w.id, u.id, 'owner'
  FROM upserted_ws w, upserted_user u
  ON CONFLICT (workspace_id, user_id) DO NOTHING
),
inserted_pat AS (
  INSERT INTO personal_access_token (user_id, name, token_hash, token_prefix, expires_at)
  SELECT u.id, '${E_TNAME}', '${TOKEN_HASH}', '${TOKEN_PREFIX}', NULL
  FROM upserted_user u
  RETURNING id
)
SELECT u.id, w.id, w.name, w.slug, p.id
FROM upserted_user u, upserted_ws w, inserted_pat p;
SQL
)"

SQL_LINE="$(printf '%s\n' "$SQL_RESULT" | grep -E '^[0-9a-f-]+\|' | tail -n 1)"
IFS='|' read -r USER_ID WS_ID WS_REAL_NAME WS_REAL_SLUG PAT_ID <<< "$SQL_LINE"

if [ -z "$WS_ID" ]; then
  echo "初始化失败：未能获取 workspace_id" >&2
  exit 1
fi

if [ "$JSON_OUT" -eq 1 ]; then
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$SERVER_URL" "$WS_ID" "$WS_REAL_NAME" "$WS_REAL_SLUG" "$USER_ID" "$PAT_ID" "$RAW_TOKEN" <<'PY'
import json, sys
print(json.dumps({
    "server_url": sys.argv[1],
    "workspace_id": sys.argv[2],
    "workspace_name": sys.argv[3],
    "workspace_slug": sys.argv[4],
    "user_id": sys.argv[5],
    "token_id": sys.argv[6],
    "token": sys.argv[7],
}, ensure_ascii=False))
PY
  else
    json_escape() {
      printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n' ' '
    }
    printf '{"server_url":"%s","workspace_id":"%s","workspace_name":"%s","workspace_slug":"%s","user_id":"%s","token_id":"%s","token":"%s"}\n' \
      "$(json_escape "$SERVER_URL")" "$(json_escape "$WS_ID")" "$(json_escape "$WS_REAL_NAME")" \
      "$(json_escape "$WS_REAL_SLUG")" "$(json_escape "$USER_ID")" "$(json_escape "$PAT_ID")" "$(json_escape "$RAW_TOKEN")"
  fi
else
  cat <<EOF
============================================================
免邮箱初始化完成（永久有效 Key，不会发送任何邮件）
  Server URL    : ${SERVER_URL}
  Workspace ID  : ${WS_ID}
  Workspace Name: ${WS_REAL_NAME} (${WS_REAL_SLUG})
  API Key (PAT) : ${RAW_TOKEN}
============================================================
提示：将以上信息填入 Luna Agent 桌面端「设置 → 私有服务器」后，
      手机端与电脑端配对连上时，会自动为手机端分配专属 Key。
EOF
fi
