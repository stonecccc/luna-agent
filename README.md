<div align="center">

<img src="docs/assets/hero-banner.png" alt="Luna Agent Hero Banner" width="100%" />

# Luna Agent

**2 步 60 秒上手：电脑 1 行命令装好，手机扫一下 3 秒直连你的 AI 助手团队**  
**Native Apple AI Agent Client — 1-Line Mac Setup & 3-Second QR Direct Connect**

<p>
  <a href="https://github.com/stonecccc/luna-agent/releases/latest"><img src="https://img.shields.io/github/v/release/stonecccc/luna-agent?label=Release&logo=github" alt="Latest Release" /></a>
  <a href="https://testflight.apple.com/join/XZb7qEkk"><img src="https://img.shields.io/badge/TestFlight-Join%20Public%20Beta-0D96F6?logo=apple&logoColor=white" alt="Join TestFlight Public Beta" /></a>
  <a href="https://github.com/stonecccc/luna-agent/actions/workflows/privacy-secret-guard.yml"><img src="https://img.shields.io/github/actions/workflow/status/stonecccc/luna-agent/privacy-secret-guard.yml?branch=main&label=Privacy%20Guard&logo=github" alt="Privacy Guard" /></a>
  <a href="https://github.com/stonecccc/luna-agent/actions/workflows/ci-lint.yml"><img src="https://img.shields.io/github/actions/workflow/status/stonecccc/luna-agent/ci-lint.yml?branch=main&label=CI%20Lint&logo=github" alt="CI Lint" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
  <img src="https://img.shields.io/badge/Platforms-iOS%20%7C%20iPadOS%20%7C%20macOS%20%7C%20watchOS-000000?logo=apple" alt="Apple Platforms" />
</p>

<p>
  <a href="#小白-2-步-60-秒上手"><strong>2 步 60 秒上手</strong></a> · <a href="https://testflight.apple.com/join/XZb7qEkk"><strong>安装手机版（TestFlight）</strong></a> · <a href="https://github.com/stonecccc/luna-agent/releases/latest"><strong>Mac 安装包（Releases）</strong></a> · <a href="#核心特色">核心特色</a> · <a href="#english-quick-start">English</a> · <a href="#开发者与高级部署">高级部署（Docker / Xcode）</a>
</p>

</div>

---

<a id="小白-2-步-60-秒上手"></a>

## 小白 2 步 60 秒上手（零 Docker · 免手填地址与口令）

> 不需要懂服务器，不需要装 Docker，也不需要手动填网址或密钥。**看电脑一眼、举起手机一扫，3 秒直接开聊。**

### 第 1 步 · 电脑端 1 行命令装好并弹出二维码（Mac）

打开 Mac 上的「终端」，粘贴下面这 1 行命令并回车（约 30 秒自动配齐，**不会覆盖或影响你电脑上已有的助手配置**）：

```bash
curl -fsSL https://raw.githubusercontent.com/stonecccc/luna-agent/main/Scripts/install-mac.sh | bash
```

完成后，如果电脑还没连过 AI 账号，会先用 1 步引导登录已有 AI 账号或粘贴 1 个 API Key（也可先跳过稍后配），随后屏幕会**自动置顶弹出高清配对二维码**（终端也会同步显示兜底二维码），并自动设好电脑重启后保持在线。

- 以后随时想再看二维码：在终端输入 `luna-pair`
- 遇到连不上时一键体检并自动修复：在终端输入 `luna doctor --fix`
- 查看或单独移除已连手机：在终端输入 `luna devices`

### 第 2 步 · 手机装 Luna，对准屏幕扫一下，3 秒直连

1. 在 iPhone / iPad 安装苹果官方 [TestFlight](https://apps.apple.com/app/testflight/id899247664)，然后点此加入公测：**[安装 Luna Agent 公测版](https://testflight.apple.com/join/XZb7qEkk)**（Mac 预编译安装包可在 **[GitHub Releases](https://github.com/stonecccc/luna-agent/releases/latest)** 获取）。
2. 打开手机上的 Luna，首屏默认使用**官方中转（`https://llmrelay.ai`）**，直接对准电脑屏幕上的二维码一扫即可；如需自建服务端，可在首屏或「设置 → 服务与接口」一键切换为**私有化部署**并填写自有网关/中转地址。
3. **3 秒内自动校验连通并直接进入聊天**——支持**三级竞速直连 + 局域网自动发现（Bonjour）**，在家同 Wi-Fi 毫秒级极速直连，外出时自动无缝切到加密通道，无需手动切换。

> **Mac 安装包（`.dmg`）小贴士：** 首次双击打开从 [GitHub Releases](https://github.com/stonecccc/luna-agent/releases/latest) 下载的 Mac 安装包时，如果系统提示“无法验证开发者”，只需右键点一下图标选「打开」（或在「系统设置 → 隐私与安全性」点「仍要打开」）即可正常使用；希望离开电脑时手机也一直在线，建议插电并在「系统设置 → 电池 / 节能」开启“防止自动进入睡眠”。

> **安全说明：** 每次生成的二维码都使用 **5 分钟一次即焚安全配对码**（不把长期主口令印进二维码），扫码后每台手机都会获得专属独立凭证并保存在苹果本机 Keychain，丢手机可随时在电脑端单独吊销。配对阶段同步完成设备公钥指纹钉扎，日常通信走同 Wi-Fi 局域网直连或 HTTPS / Tailscale 加密通道（独立盲转发业务隧道将随后续版本切换）。

---

<p align="center">
  <img src="docs/images/feature-04-ecosystem.png" alt="Mac / iPad / iPhone / Apple Watch 四端原生协同" width="100%" />
</p>

<a id="核心特色"></a>

## 核心特色

| 核心板块 | 解决什么问题 | 关键能力 |
|---|---|---|
| **个人助理** | 告别多端切换，一个入口管日常 | 一句话交代、Gemini Live 实时语音通话与异步派活、Apple Health 每日健康打分与趋势解读、交互式一键确认卡片、按场景浮现专属界面 |
| **多机器人协作团队** | 复杂任务并行提效、不互相干扰 | 总管分诊 + 多专职 Agent 协同、独立干净上下文、简单任务直出 / 复杂任务自动拆解并行 |
| **看板管理** | 多线推进一目了然、拍板零遗漏 | 全局任务看板与协作态势沙盘、待确认项醒目聚合、详情页内置交互卡片一键拍板、完成后自动收口归档 |

### 1. 个人助理（Personal Assistant）

<p align="center">
  <img src="docs/images/feature-01-assistant.png" alt="个人助理与一键确认交互卡片" width="100%" />
</p>

- **唯一默认总入口「一句话交代」**：日常问答、待办跟进与个人健康管理一站式直达，不用在多个应用与对话间来回切换。
- **Gemini Live 实时语音通话**：聊天页一键开启低延迟全双工语音对话，支持自然插话打断与实时转写，通话中即可直接将复杂事项异步派发给后台智能体团队并行处理。
- **Apple Health 每日健康打分与趋势解读**：原生接入苹果健康指标，自动提炼今日健康评分与直观易懂的趋势建议。
- **交互式确认卡片**：重要选择与确认项支持一键点选，免去手机端反复打字，单手即可快速回应。
- **行动导向通知中心与苹果原生联动**：待确认、执行进度与异常提醒按优先级聚合，支持一键直达处理；并原生支持 iOS 灵动岛实时活动、快捷指令 / 侧面操作按钮与 iCloud 多端偏好同步。
- **场景自适应专属工作界面**：根据当前对话场景自动浮现对应的专属视图，专注当下任务、用完即隐。

### 2. 多机器人协作团队（Multi-Agent Team）

<p align="center">
  <img src="docs/images/feature-02-team.png" alt="多机器人协作团队与独立上下文并行推进" width="100%" />
</p>

- **总管分诊 + 多专职 Agent 并行协同**：由总管按需调度开发、设计、调研、视频、运维等专职智能体分工协作，各展所长。
- **独立干净上下文，互不串台**：每个 Agent 都在各自独立的上下文与工作空间中推进，多线并行绝不互相污染。
- **快慢分层，前台始终清爽**：简单任务快速直出结果；复杂任务自动拆解并由团队并行交付，前台始终保持简洁单入口体验。

### 3. 看板管理（Kanban & Collaboration Hub）

<p align="center">
  <img src="docs/images/feature-03-kanban.png" alt="全局任务看板与协作态势沙盘" width="100%" />
</p>

- **全局任务看板与排队硬队列**：实时掌握每个 Agent 的推进进度、计划步骤（完整 Markdown 渲染）与阶段性交付成果；支持「排队中」分区查看、置顶调优与左滑取消。
- **待确认项醒目聚合**：所有等待你拍板的事项自动汇总高亮，关键卡点绝不会被长对话淹没。
- **详情页一键拍板与自动归档**：任务详情页内置交互确认卡片，点一下即可确认推进；交付完成后自动收口归档，保持看板清爽有序。

---

<a id="english-quick-start"></a>

## English — 2-Step 60-Second Quick Start

**Luna Agent** is a native SwiftUI client suite for **iOS, iPadOS, macOS, and watchOS** built for orchestrating multiple AI agents, real-time Gemini Live voice calls, live task boards, interactive confirmation cards, and daily Apple Health insights.

1. **Set up your Mac in 1 command (zero Docker, non-destructive to existing setups):**
   ```bash
   curl -fsSL https://raw.githubusercontent.com/stonecccc/luna-agent/main/Scripts/install-mac.sh | bash
   ```
   A high-contrast QR code pops up automatically (with terminal QR fallback). Use `luna-pair` anytime to show a fresh 5-minute single-use QR code, or `luna doctor --fix` for automated health checks.
2. **Install on iPhone / iPad via [Apple TestFlight](https://testflight.apple.com/join/XZb7qEkk)** (or grab the latest macOS package from [GitHub Releases](https://github.com/stonecccc/luna-agent/releases/latest)), open the app, and scan the QR code — defaults to the **Official Relay (`https://llmrelay.ai`)** for zero-config setup, or switch to **Self-Hosted (Private Deployment)** right on onboarding or in **Settings → API & Services** to point at your own gateway/relay. Connects in ~3 seconds over local Wi-Fi with automatic fallback to encrypted remote channels.

---

<a id="开发者与高级部署"></a>

## 开发者与高级部署（普通用户可跳过）

<details>
<summary><strong>展开查看：公网服务器自托管（Docker Compose）与 Xcode 16 源码编译</strong></summary>

### 1. 系统架构（自托管视角）

```mermaid
flowchart LR
  subgraph Apple["Apple Native Clients"]
    IOS["iPhone / iPad<br/>SwiftUI"]
    MAC["macOS Workbench<br/>Desktop Bridge"]
    WATCH["Apple Watch<br/>Voice & Alerts"]
  end

  subgraph Transport["Pairing & Encrypted Transport"]
    LAN["LAN Direct / Tailscale / Tunnel<br/>One-Time Pair v3 + Keychain Token"]
    RELAY["Optional Blind Relay<br/>QR-Pinned X25519 Identity"]
  end

  subgraph Host["Host / Self-Hosted Backend"]
    GW["Luna Agent Engine<br/>Multi-Agent Core"]
    DB["Optional Board Stack<br/>PostgreSQL 17"]
  end

  IOS <--> LAN
  MAC <--> LAN
  WATCH <--> IOS
  LAN <--> GW
  IOS -. Optional .-> RELAY
  MAC -. Optional .-> RELAY
  GW -. Optional .-> DB
```

### 2. Linux / 家庭服务器 / 公网服务器一体化自托管（Docker Compose）

适合希望在 Linux / Ubuntu 家庭服务器、局域网或公网 VPS 上**一条命令拉起全套服务（内置 OpenMausBot 引擎 + Luna Relay + 看板前后端 + PostgreSQL，宿主机无需装 Node.js）**的用户：

```bash
git clone https://github.com/stonecccc/luna-agent.git
cd luna-agent/deploy/selfhost

# 家庭服务器 / 局域网 / Tailscale 直连（无需域名，自动绑定 0.0.0.0）
./quickstart.sh --lan

# 公网域名 + Caddy 自动 HTTPS
./quickstart.sh --domain la.example.com --email you@example.com --with-caddy
```

或手动通过 Docker Compose 启动：

```bash
cd deploy/selfhost
cp .env.example .env   # 按说明填写地址（直连可设 BIND_HOST=0.0.0.0）与密钥
docker compose up -d --build
```

部署完成后，在 Luna Agent App 首次引导或「设置 → 服务与接口」切换为**私有化部署**，导入自动生成的 `deploy/selfhost/luna.env.generated.json`（含永久主 Key）或手动填入地址即可。

### 3. Xcode 16+ 源码编译（iOS / macOS / watchOS）

1. 用 Xcode 16+ 打开仓库根目录的 `.xcodeproj` 工程文件。
2. 在各 Target 的 **Signing & Capabilities** 选择你自己的 Apple Developer Team，按需修改 Bundle Identifier（默认占位 `app.lunaagent.client.*`）。
3. 选择目标设备编译运行，首次打开后直接扫码或展开底部「高级连接」填写配置即可。

### 4. 相关文档

| 文档 | 说明 |
|---|---|
| [`docs/self-hosting.md`](docs/self-hosting.md) | Docker Compose 部署、反向代理（Caddy / Nginx / Cloudflare Tunnel）与备份 |
| [`docs/pairing-and-relay.md`](docs/pairing-and-relay.md) | 配对协议、公钥钉扎与中继架构说明 |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | 本地开发流、Conventional Commits 与 PR 检查清单 |
| [`SECURITY.md`](SECURITY.md) | 漏洞上报与零隐私守卫红线 |
| [`CHANGELOG.md`](CHANGELOG.md) | 版本变更记录 |

</details>

---

## License

Released under the [MIT License](LICENSE).
