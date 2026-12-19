# Self-Hosting Guide / 私有化部署指南

This guide explains how to deploy the all-in-one Luna Agent self-hosted stack with zero external cloud dependencies. All agents, tasks, sessions, images, and file uploads stay on your own server.

本指南介绍如何一键部署无外部云依赖的 Luna Agent 私有化一体化服务端，所有智能体、任务、会话、图片与附件均运行在你自己的服务器上。

---

## Components / 包含组件

- **OpenMausBot Engine (`openmausbot`)**: Multi-agent AI runtime installed from the official npm package inside Docker (`openmausbot_data` volume, no host Node.js required).
- **Luna Relay (`relay`)**: Pairing WebSocket relay (`0.0.0.0:18106`) and optional remote config sync (`relay_config` volume).
- **PostgreSQL 17 (`pgvector`)**: Persistent storage for tasks and sessions (`pgdata` volume).
- **Backend & Web Frontend**: Task API, WebSocket, file uploads (`/uploads/*`, backed by `backend_uploads` volume or optional S3 / R2 / MinIO), and web console.
- **Optional Caddy Reverse Proxy**: Automatic HTTPS certificates via `--with-caddy`.

---

## 1. Quick Deploy (Linux / Ubuntu / macOS) / 一键部署

All templates live in [`deploy/selfhost/`](../deploy/selfhost/). Only Docker Engine + Docker Compose v2 are required on the host.

```bash
# Linux / Ubuntu: install Docker if needed
curl -fsSL https://get.docker.com | sh

# Clone repository and enter selfhost directory
git clone https://github.com/stonecccc/luna-agent.git
cd luna-agent/deploy/selfhost
chmod +x quickstart.sh bootstrap-key.sh
```

### Option A: Home Server / LAN / Tailscale Direct Mode (No Domain Needed) / 家庭服务器局域网直连

```bash
./quickstart.sh --lan
# Or specify a fixed LAN / Tailscale IP:
# ./quickstart.sh --lan --host <server-lan-ip>
```

### Option B: Public Server with Ports 80/443 (Auto HTTPS) / 公网域名自动 HTTPS

```bash
./quickstart.sh --domain la.example.com --email you@example.com --with-caddy
```

### Option C: Localhost Only or Existing Nginx / Cloudflare Tunnel

```bash
# Localhost experience (127.0.0.1 only)
./quickstart.sh

# Behind existing Nginx or Cloudflare Tunnel
./quickstart.sh --domain la.example.com --email you@example.com
```

When using your own reverse proxy, refer to `deploy/selfhost/nginx.conf.example` or `deploy/selfhost/cloudflared.yml.example`:

- `/pi-link/*`, `/api/luna-config*`, `/api/luna-announcements` → `127.0.0.1:18106` (Luna Relay, before generic `/api/*`)
- `/ws`, `/api/*`, `/uploads/*`, `/health`, `/v1/*` → `127.0.0.1:18090` (Backend)
- All remaining paths → `127.0.0.1:13000` (Frontend)

---

## 2. Mail Login Configuration (Optional) / 登录邮件配置

If you need email verification login, configure either SMTP or Resend in `deploy/selfhost/.env` and restart with `docker compose up -d`:

- **SMTP**: `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM_EMAIL`
- **Resend**: `RESEND_API_KEY`, `RESEND_FROM_EMAIL`
- **Local testing only**: `MULTICA_DEV_VERIFICATION_CODE=123456` (remove before production)

---

## 3. Connect Luna Agent Clients / 客户端接入

1. **First-time OpenMausBot Pairing (Docker Bridge) / 首次配对登录 OpenMausBot**：Because OpenMausBot runs behind Docker bridge networking, the first browser login requires a one-time pairing code. Run the command below inside `deploy/selfhost` (the code is printed only to your terminal and never written to disk; you can also pass `--pair` to `./quickstart.sh`):

   ```bash
   docker compose exec openmausbot openmausbot pair
   ```

2. Open **OpenMausBot** (`http://<server-ip>:8799` in `--lan` mode, or your configured `OMB_PUBLIC_URL` HTTPS reverse proxy in `--domain` mode), complete pairing, and sign in to your AI provider or configure API keys (or set `OMB_*_API_KEY` in `.env`).
3. Open **Luna Agent** (iOS / macOS) → select **Self-Hosted (Private Deployment)** (or switch in **Settings → API & Services**).
4. Import `deploy/selfhost/luna.env.generated.json` (automatically generated with Schema v4 endpoints and the permanent board master key under `selfhostBoard.masterKey`), or fill in the addresses manually.

Re-issue a master key at any time:

```bash
cd deploy/selfhost
./quickstart.sh --regen-key
# Or directly:
./bootstrap-key.sh --workspace default --slug default --server-url https://la.example.com
```

---

## 4. Storage, Backup & Upgrades / 存储、备份与升级

- **Local data volumes**: Periodically snapshot `openmausbot_data`, `pgdata`, `backend_uploads`, and `relay_config`.
- **Object storage (optional)**: Set `S3_BUCKET`, `AWS_ENDPOINT_URL`, `AWS_ACCESS_KEY_ID`, and `AWS_SECRET_ACCESS_KEY` in `.env`, then restart.
- **Upgrade**:

```bash
cd deploy/selfhost
docker compose pull
docker compose build --no-cache openmausbot relay
docker compose up -d
```
