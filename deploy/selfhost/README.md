# Luna Agent 一键自托管部署指南（3 分钟跑通三件套）

本目录提供一套**开箱即用、零外部云依赖**的私有化部署方案，一条命令即可将 **OpenMausBot AI 引擎 + Luna Relay 中继 + 看板（Backend / Frontend / PostgreSQL）** 三件套全部拉起。

> **上游依赖与协议声明：** OpenMausBot（`openmausbot`，[Apache-2.0](https://github.com/milind-soni/OpenMausBot)）作为标准外部依赖，通过官方 npm 包 / CLI 安装运行。本仓库**不复制任何上游源码**，方便随时跟随官方升级。

## 架构一览

| 组件 | 作用 | 部署方式 | 默认本机端口 |
| --- | --- | --- | --- |
| **OpenMausBot 引擎** | 多智能体对话、工具调用与自动化执行 | 官方 npm 包（`npx openmausbot` / 全局 CLI） | `8799` |
| **Luna Relay** | Mac 与 iPhone 配对中继（TLS/WSS 传输加密，`/pi-link/v1`）与可选配置同步 | Docker Compose（构建自 `../../Relay`） | `18106` |
| **看板后端 + 前端 + PostgreSQL** | 任务协作、WebSocket、图片与附件本地存储（`/uploads/*`） | Docker Compose | `18090` / `13000` |
| **Caddy（可选）** | 公网自动签发 Let's Encrypt HTTPS 证书并统一反代 | Docker Compose（`--profile caddy`） | `80` / `443` |

---

## 1. 3 分钟一条命令跑通三件套

先准备 Docker（含 Compose v2）与 Node.js 24+（供 OpenMausBot 官方 CLI 使用），进入 `deploy/selfhost/` 目录执行：

### 方式 A：本机体验（无需域名，最快跑通）

```bash
cd deploy/selfhost
chmod +x quickstart.sh
./quickstart.sh
```

脚本会自动：
1. 检查 Docker 与 Node.js 环境；
2. 自动生成 `.env`（含随机密钥，权限 `600`）；
3. 构建并启动 **PostgreSQL + 看板前后端 + Luna Relay** 并等待健康检查通过；
4. 检查本机 OpenMausBot 引擎状态并输出连接地址。

若本机尚未启动 OpenMausBot，按屏幕提示再执行一行（或直接加 `--start-engine` 参数）：

```bash
npx -y openmausbot --port 8799
# 或全局安装后启动：
# npm install -g openmausbot && openmausbot
```

### 方式 B：公网服务器部署（自带自动 HTTPS）

适用于服务器 80/443 公网可达，且已将域名解析到本机：

```bash
cd deploy/selfhost
chmod +x quickstart.sh
./quickstart.sh --domain la.example.com --email you@example.com --with-caddy
```

### 方式 C：接在已有 Nginx 或 Cloudflare Tunnel 后

去掉 `--with-caddy` 运行 `./quickstart.sh --domain la.example.com --email you@example.com`，再参考同目录下的 `nginx.conf.example` 或 `cloudflared.yml.example` 配置反代：

- `/pi-link/v1`、`/pi-link/health`、`/api/luna-config*`、`/api/luna-announcements` → 转发到 **`127.0.0.1:18106`（Luna Relay）**（须排在通用 `/api/*` 之前）
- `/ws`、`/api/*`、`/uploads/*`、`/health`、`/v1/*` → 转发到 **`127.0.0.1:18090`（看板后端）**
- 其余路径 → 转发到 **`127.0.0.1:13000`（看板前端）**

---

## 2. Luna Agent App 接入（macOS / iOS / watchOS）

脚本跑通后会输出完整的连接地址，也可直接导入自动生成的 `luna.env.generated.json`（权限 `600`，请勿提交到 Git）：

| 配置项 | 本机体验模式 | 公网 HTTPS 模式 |
| --- | --- | --- |
| **看板服务器地址** | `http://127.0.0.1:13000` | `https://la.example.com` |
| **Luna Relay WebSocket** | `ws://127.0.0.1:18106/pi-link/v1` | `wss://la.example.com/pi-link/v1` |
| **OpenMausBot 引擎地址** | `http://127.0.0.1:8799` | `http://127.0.0.1:8799`（或你的内网/反代地址） |

1. **桌面端（macOS）**：打开 Luna Agent → 设置 → 连接配置，填入上方地址（或导入 `luna.env.generated.json`）。
2. **手机端（iOS / watchOS）**：在桌面端打开「手机配对二维码」，用手机端 Luna Agent 扫码即可通过自托管 Relay（TLS/WSS 传输加密）建立配对通道，并自动下发手机专属密钥到本地 Keychain（免邮箱登录）。

如需手动重新签发永久主 Key：

```bash
./bootstrap-key.sh --workspace default --slug default --server-url https://la.example.com
```

---

## 3. 常见扩展配置

- **登录邮件（可选）**：在 `.env` 中配置 SMTP（`SMTP_*`）或 Resend（`RESEND_API_KEY`），或仅内网测试时设置 `MULTICA_DEV_VERIFICATION_CODE=123456`（上线前清空），执行 `docker compose up -d` 生效。
- **对象存储（可选）**：图片与附件默认保存在本地 Docker 卷 `backend_uploads`；若需切 S3 / R2 / MinIO，在 `.env` 填写 `S3_BUCKET` 与 `AWS_*` 变量后重启即可。
- **备份与升级**：
  - 数据备份：定期备份 Docker 卷 `pgdata`、`backend_uploads`、`relay_config`。
  - 升级三件套：
    ```bash
    docker compose pull && docker compose up -d --build
    npm install -g openmausbot@latest
    ```
