# Luna Agent 多端基础标准化规范（Desktop / Web / iOS）

> 适用范围：Luna Agent macOS 桌面端、iOS 手机端、Web 网页端。  
> 核心目标：**单一产品品牌、同一套信息架构、同一份配置与数据模型、同一套视觉与状态语义**。

## 1. 品牌与命名红线（全端强制）

- 唯一对外产品名：**Luna Agent**。
- 所有界面文案、窗口标题、按钮、提示、设置项、通知与错误信息中，**禁止出现** `Pi Link`、`Pi Web`、`Pi`、`Multica`、`multica.ai`。
- 兼容性保留范围（仅限底层技术实现，不得暴露给用户）：
  - App Bundle ID（如 `app.lunaagent.client.mac`）保持不变，避免钥匙串与升级失效。
  - 默认后端域名（云端任务接口、集团公告板、中继服务、模型网关）保持兼容。
- 完整术语字典见 [`terminology.json`](./terminology.json)。

## 2. 信息架构与导航对齐（三端一致）

三端共用 4 个核心业务模块，仅按屏幕形态做响应式布局适配：

| 模块标识 | 统一中文名 | 桌面端（macOS） | 网页端（Web） | 手机端（iOS） |
|---|---|---|---|---|
| `workbench` | 工作台 | 左侧主导航第 1 项 + 三栏概览 | 左侧主导航第 1 项 + 仪表盘 | 底部 Tab 第 1 项 |
| `sessions` | 会话 | 左侧主导航第 2 项 + 中间列表/右侧详情 | 左侧主导航第 2 项 + 列表/详情 | 底部 Tab 第 2 项 |
| `board` | 看板 | 左侧主导航第 3 项 + 状态分组 | 左侧主导航第 3 项 + 状态看板 | 底部 Tab 第 3 项 |
| `offices` | 办公室 | 左侧主导航第 4 项 + 员工工位 | 左侧主导航第 4 项 + 办公室视图 | 底部 Tab 第 4 项 |
| `pairing` | 本机与配对 | 左侧「连接与系统」分组 | 仅引导扫码/查看在线设备 | 顶部/设置入口扫码配对 |
| `settings` | 设置 | 左侧「连接与系统」分组（`⌘,`） | 左下角/顶部设置入口 | 顶部设置入口 |

### 桌面端与网页端三栏布局标准
- **左栏（导航轨，210–268pt）**：品牌头 + 快捷派单按钮（`⌘N`）+ 核心 4 模块 + 办公室筛选 + 本机与设置 + 左下角云端连接状态条。
- **中栏（列表/概览，350–640pt）**：指标卡/公告板、任务检索列表、看板状态筛选或办公室员工卡片。
- **右栏（详情工作区，自适应）**：任务编号/状态切换/重跑操作栏 + 完整内容 + 讨论评论流 + 底部回复输入框。

## 3. 设计令牌（Design Tokens）与深浅色规范

- 视觉真值源：[`design-tokens.json`](./design-tokens.json)（JSON 规范）与 [`design-tokens.css`](./design-tokens.css)（Web CSS 变量），苹果端通过 `Shared/LunaTheme.swift` 与其保持一一对应。
- 状态语义色三端完全一致：
  - 进行中 / 主操作：品牌蓝（`accent`）
  - 待验收 / 需关注：琥珀黄（`warning`）
  - 已完成 / 在线：翠绿（`success`）
  - 失败 / 异常：警示红（`danger`）

## 4. 统一数据模型与状态机

- Apple 双端（macOS + iOS）共享 `Shared/` 目录下的核心层：
  - `Shared/LunaModels.swift`（领域模型与状态枚举）
  - `Shared/LunaMulticaClient.swift`（云端任务接口客户端）
  - `Shared/LunaStore.swift`（状态容器、轮询与本地缓存）
  - `Shared/LunaGroupBoard.swift`（集团公告板客户端与状态）
  - `Shared/LunaConfigFile.swift`（统一配置文件读写与连通性探测）
  - `Shared/LunaTheme.swift`（统一色彩与样式常量）
- 任务状态机三端统一映射为 4 个主状态（待开始 / 进行中 / 待验收 / 已完成）+ 受阻提醒，不在不同端发明不同文案。

## 5. 统一配置契约与密钥安全

- 配置文件规范见 [`luna-config.schema.json`](./luna-config.schema.json)（`schemaVersion = 1`）。
- macOS 桌面端配置文件路径：`~/Library/Application Support/LunaAgent/config.json`。
- **凭据隔离原则**：访问令牌（Token）、配对密钥与密码**严禁写入** `config.json`、`localStorage` 或日志；macOS / iOS 一律存入系统钥匙串（Keychain），Web 端仅允许使用 HttpOnly 安全 Cookie 或会话令牌。

## 6. 多端发布与验收清单

1. **命名巡检**：发布前全仓扫描用户可见文案，确保无旧品牌名残留。
2. **双端编译验收**：Apple 侧修改 `Shared/` 后必须同时验证 macOS 与 iOS 目标编译通过。
3. **跨端数据联调**：同一账号在桌面端、网页端、手机端新建/评论/改状态后，刷新可互相看到一致状态。
4. **真机/本机回读**：桌面端需实际启动 `.app` 验证窗口与界面；iOS 上传 TestFlight 后需回读构建状态为 `VALID` 且进入老板测试组。
