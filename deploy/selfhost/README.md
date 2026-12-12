# Luna Agent 自托管一体化部署指南（Docker Compose）

本目录提供一套**开箱即用、零外部云依赖**的一体化私有部署方案。一条命令即可在 Docker 中同时拉起 **OpenMausBot 引擎 + Luna Relay 中继 + 看板（Backend / Frontend / PostgreSQL）**，宿主机**无需单独安装 Node.js 24+**。

> **提示：** 个人 Mac 用户无需 Docker，推荐直接使用根目录 `Scripts/install-mac.sh` 一行命令安装并扫码直连。

## 架构一览

| 组件 | 作用 | 部署方式 | 数据卷 | 默认端口 |
| --- | --- | --- | --- | --- |
| **OpenMausBot 引擎** | 多智能体对话、工具调用与自动化执行 | Docker Compose（官方 npm 包，不复制源码） | `openmausbot_data` | `8799` |
| **Luna Relay** | Mac / iPhone 配对中继（WSS/WS）与可选配置同步 | Docker Compose（构建自 `../../Relay`） | `relay_config` | `18106` |
| **看板后端 + 前端 + PostgreSQL** | 任务协作、WebSocket、图片与附件本地存储（`/uploads/*`） | Docker Compose | `pgdata`、`backend_uploads` | `18090` / `13000` |
| **Caddy（可选）** | 公网自动签发 Let's Encrypt HTTPS 证书并统一反代 | Docker Compose（`--profile caddy`） | `caddy_data`、`caddy_config` | `80` / `443` |

---

## 0. Linux / Ubuntu 一键前置准备与拉取代码

全新 Linux / Ubuntu 服务器只需安装 Docker（含 Compose v2）与 Git：

```bash
# 1. 安装 Docker Engine 与 Compose v2（已安装可跳过）
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker "$USER" && newgrp docker

# 2. 拉取仓库并进入自托管目录
git clone https://github.com/stonecccc/luna-agent.git
cd luna-agent/deploy/selfhost
chmod +x quickstart.sh bootstrap-key.sh
```

---

## 1. 一条命令启动全套服务（按场景三选一）

### 方式 A：家庭服务器 / 局域网 / Tailscale 直连（推荐内网服务器）

无需域名、无需公网反代，自动监听 `0.0.0.0` 并探测本机局域网 IP：

```bash
./quickstart.sh --lan
# 如需指定固定局域网 IP 或 Tailscale 地址：
# ./quickstart.sh --lan --host <服务器IP或内网域名>
```

### 方式 B：公网服务器部署（自带 Caddy 自动 HTTPS）

适用于服务器 80/443 公网可达，且已将域名解析到本机：

```bash
./quickstart.sh --domain la.example.com --email you@example.com --with-caddy
```

### 方式 C：本机体验 / 接在已有 Nginx 或 Cloudflare Tunnel 后

- **本机体验（仅监听 `127.0.0.1`）**：
  ```bash
  ./quickstart.sh
  ```
- **已有 Nginx / Cloudflare Tunnel**：去掉 `--with-caddy` 运行 `./quickstart.sh --domain la.example.com --email you@example.com`，再参考同目录下的 `nginx.conf.example` 或 `cloudflared.yml.example` 配置反代：
  - `/pi-link/v1`、`/pi-link/health`、`/api/luna-config*`、`/api/luna-announcements` → 转发到 **`127.0.0.1:18106`（Luna Relay）**（须排在通用 `/api/*` 之前）
  - `/ws`、`/api/*`、`/uploads/*`、`/health`、`/v1/*` → 转发到 **`127.0.0.1:18090`（看板后端）**
  - 其余路径 → 转发到 **`127.0.0.1:13000`（看板前端）**

> 脚本执行完成后会自动：生成 `.env`（权限 `600`）、构建并拉起全部 5 个容器（`postgres`、`backend`、`frontend`、`relay`、`openmausbot`）、等待健康检查通过，并自动签发永久主 Key 写入 `luna.env.generated.json`（权限 `600`）。  
> 旧版 `install.sh` 已收口为 `quickstart.sh` 的兼容转发入口，请统一使用 `./quickstart.sh`。

---

## 2. Luna Agent App 接入（iOS / macOS / watchOS）

| 配置项 | 家庭服务器 / 局域网模式（`--lan`） | 公网 HTTPS 模式（`--domain`） |
| --- | --- | --- |
| **OpenMausBot 引擎地址** | `http://<服务器IP>:8799` | 仅本机监听；如需公网接入请通过独立 HTTPS 反代暴露并在 `.env` 配置 `OMB_PUBLIC_URL`（或经 Tailscale / SSH 隧道访问） |
| **看板 Web 地址** | `http://<服务器IP>:13000` | `https://la.example.com` |
| **Luna Relay WebSocket** | `ws://<服务器IP>:18106/pi-link/v1` | `wss://la.example.com/pi-link/v1` |

1. **首次配对登录 OpenMausBot（Docker 桥接必做）**：在 Docker 桥接网络下，浏览器首次打开 OpenMausBot 网页会触发安全配对登录。请在 `deploy/selfhost` 目录执行以下命令获取一次性配对码（仅在终端显示，请勿写入明文文件），也可在启动时加 `./quickstart.sh --pair` 自动执行：
   ```bash
   docker compose exec openmausbot openmausbot pair
   ```
2. **配置 AI 模型**：完成配对登录后，在 OpenMausBot 网页中完成模型账号登录或填入 API Key；也可直接在 `.env` 中填入 `OMB_OPENAI_API_KEY` / `OMB_ANTHROPIC_API_KEY` / `OMB_GEMINI_API_KEY` / `OPENAI_COMPAT_URL` 等环境变量并重启容器。
3. **连接 Luna Agent App**：打开 Luna Agent → 选择「私有化部署」（或在「设置 → 服务与接口」切换），直接导入 `deploy/selfhost/luna.env.generated.json`（已内置 `api.e2eeRelayURL`、`api.mausBotURL` 及 `selfhostBoard.masterKey` 永久主 Key），或手动填入上方地址。
4. **随时重签永久主 Key**：
   ```bash
   ./quickstart.sh --regen-key
   # 或直接调用：
   ./bootstrap-key.sh --workspace default --slug default --server-url http://<服务器IP>:13000
   ```

---

## 3. 常见扩展、备份与升级

- **登录邮件（可选）**：在 `.env` 中配置 SMTP（`SMTP_*`）或 Resend（`RESEND_API_KEY`），或仅内网测试时设置 `MULTICA_DEV_VERIFICATION_CODE=123456`（上线前清空），执行 `docker compose up -d` 生效。
- **对象存储（可选）**：图片与附件默认保存在本地 Docker 卷 `backend_uploads`；若需切 S3 / R2 / MinIO，在 `.env` 填写 `S3_BUCKET` 与 `AWS_*` 变量后重启即可。
- **数据备份**：定期备份 Docker 卷 `openmausbot_data`、`pgdata`、`backend_uploads`、`relay_config`。
- **一键升级全套服务（含 OpenMausBot 最新版）**：
  ```bash
  docker compose pull
  docker compose build --no-cache openmausbot relay
  docker compose up -d
  ```
