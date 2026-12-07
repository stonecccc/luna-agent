# Luna Agent 远程配置与更新公告 API 说明

本接口直接复用现有 `Relay`（`Relay/src/server.mjs`）提供轻量 HTTP 能力，不另起独立服务。

## 1. 服务端启用方式

启动 `Relay` 时配置以下环境变量即可启用（未配置时保持纯 WebSocket 中继行为）：

- `PI_LINK_CONFIG_DIR`：配置持久化目录（权限 `0700`，内部文件 `0600`）
- `PI_LINK_CONFIG_TOKEN`：单用户 Bearer Token；或 `PI_LINK_CONFIG_TOKENS`（JSON 映射，如 `{"default":"<tokenA>","team-b":"<tokenB>"}`）
- 也可在 `PI_LINK_CONFIG_DIR/tokens.json` 中维护多用户令牌（不进 Git）

## 2. 接口清单

| 方法与路径 | 鉴权 | 说明 |
|---|---|---|
| `GET /api/luna-config?profile=default` | Bearer Token | 读取当前配置与 `configVersion`，默认脱敏敏感字段；支持 `ETag` / `If-None-Match` 返回 `304`；App 同步传 `includeSecrets=1` |
| `PATCH /api/luna-config?profile=default` | Bearer Token | 局部更新白名单字段，支持 `updatedBy`、`summary`，自动递增 `configVersion` 并留档历史 |
| `PUT /api/luna-config?profile=default` | Bearer Token | 全量替换配置（白名单 + Schema 校验，非法字段返回 `400` 且保留旧配置） |
| `GET /api/luna-config/history?profile=default` | Bearer Token | 查看最近 30 条变更记录（敏感字段默认脱敏） |
| `POST /api/luna-config/rollback?profile=default` | Bearer Token | 一键回滚到上一版本或指定 `targetVersion` |
| `GET /api/luna-announcements` | 无（公开只读） | 拉取版本更新公告列表，支持 `ETag` / `If-None-Match` 返回 `304` |
| `POST /api/luna-announcements` | Bearer Token | 发布或更新一条公告（含 `id`, `version`, `build`, `title`, `publishedAt`, `highlights`, `actionHint`） |

## 3. AI 侧调用示例（CLI）

```bash
export LUNA_CONFIG_API_URL="https://your-relay.example.com"
export LUNA_CONFIG_API_TOKEN="<your-bearer-token>"
export LUNA_CONFIG_ACTOR="ai:assistant"

# 读取当前配置（默认脱敏）
node Scripts/luna-config-cli.mjs get

# 局部修改配置（App 端会在前台/启动/低频轮询时自动拉取生效并弹出轻提示）
node Scripts/luna-config-cli.mjs patch \
  --summary "更新公告板与工作区地址" \
  --json '{"api":{"groupBoardURL":"https://board.example.com"}}'

# 查看历史并一键回滚
node Scripts/luna-config-cli.mjs history
node Scripts/luna-config-cli.mjs rollback --version 1

# 发布版本更新公告
node Scripts/luna-config-cli.mjs announce \
  --id "release-1.2.0" --version "1.2.0" \
  --title "Luna Agent 1.2.0 更新" \
  --highlight "支持 AI 远程调整 App 配置" \
  --highlight "新增更新公告与新用户引导" \
  --hint "在设置 → 关于与更新公告中可随时回看"
```
