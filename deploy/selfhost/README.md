# Luna Agent 私有化部署指南

本目录提供一套完整的、无外部云依赖的私有化服务端部署方案。部署完成后，所有任务数据、会话、**图片与附件上传/下载**均完全运行在您自己的服务器上，不经过任何第三方中转。

## 包含组件

- **PostgreSQL 17 (pgvector)**：业务与会话数据持久化（`pgdata` 卷）
- **后端服务**：任务 API、WebSocket、图片与附件上传（`/api/upload-file`）及静态访问（`/uploads/*`，默认存储在本地 `backend_uploads` 卷，也支持按需切 S3 / R2 / MinIO）
- **Web 前端**：管理后台与登录页
- **可选 Caddy 反代**：开启 `--with-caddy` 自动签发 HTTPS 证书

## 1. 一键部署（5 分钟）

### 方式 A：服务器有公网 80/443（自带自动 HTTPS）

```bash
chmod +x install.sh
./install.sh --domain la.example.com --email you@example.com --with-caddy
```

### 方式 B：使用已有 Nginx 或 Cloudflare Tunnel

```bash
chmod +x install.sh
./install.sh --domain la.example.com --email you@example.com
```

然后按 `nginx.conf.example` 或 `cloudflared.yml.example` 配置反向代理，确保以下路径直连后端 `127.0.0.1:18090`（避免前端代理对大图片/附件上传的体积限制）：

- `/ws`
- `/api/*`
- `/uploads/*`
- `/health`
- `/v1/*`

其余路径转发到前端 `127.0.0.1:13000`。

## 2. 配置登录邮件

在 `.env` 中配置任一种发信方式后执行 `docker compose up -d`：

- **SMTP**：填写 `SMTP_HOST`、`SMTP_PORT`、`SMTP_USERNAME`、`SMTP_PASSWORD`、`SMTP_FROM_EMAIL`
- **Resend**：填写 `RESEND_API_KEY`、`RESEND_FROM_EMAIL`
- **仅内网临时测试**：可临时设置 `MULTICA_DEV_VERIFICATION_CODE=123456`（上线后请清空）

## 3. Luna Agent 客户端接入

1. 在浏览器打开 `https://你的域名` 登录并创建工作区，在个人设置生成访问令牌（Token）。
2. 打开 Luna Agent（macOS / iOS）→ 设置 → 连接配置：
   - **服务器地址**：填写 `https://你的域名`
   - **工作区 ID** 与 **访问令牌**：填入 `./install.sh` 或 `./bootstrap-key.sh` 自动生成的永久主 Key（**无需配置 SMTP、无需邮箱验证码登录**）
3. **手机端免登录自动拿 Key**：手机端与电脑端配对连上后，电脑端会自动调用 `POST /api/tokens` 为该手机签发一把独立的 365 天专属 Key，并通过 TLS/WSS 传输加密的自托管配对通道下发到手机本地 Keychain。
4. 之后所有任务派发、会话、图片和附件上传都会直接走您的私有服务器。

### 手动重新签发永久主 Key（免邮箱）

```bash
./bootstrap-key.sh --workspace default --slug default --server-url https://你的域名
```

## 4. 本地执行节点（Daemon）接入

在需要执行任务的电脑上，将守护进程指向您的私有域名：

```bash
multica config set server_url https://你的域名
multica config set app_url https://你的域名
multica login
multica daemon start
```

## 5. 图片与附件存储说明

- **默认本地存储**：上传的图片与文件写入 Docker 卷 `backend_uploads`（容器内 `/app/data/uploads`），返回的访问地址自动为 `https://你的域名/uploads/...`。
- **可选对象存储**：在 `.env` 中配置 `S3_BUCKET`、`AWS_ENDPOINT_URL`、`AWS_ACCESS_KEY_ID`、`AWS_SECRET_ACCESS_KEY` 后重启即可切换至任意 S3 / R2 / MinIO。

## 6. 备份与升级

- **数据备份**：定期备份 Docker 卷 `pgdata` 和 `backend_uploads`。
- **升级镜像**：`docker compose pull && docker compose up -d`。
