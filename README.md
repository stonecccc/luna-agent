<div align="center">

<img src="docs/assets/hero-banner.png" alt="Luna Agent Hero Banner" width="100%" />

# Luna Agent

**Native Apple Multi-Platform AI Agent Client & Self-Hostable Relay Suite**  
**原生 Apple 全平台 AI 智能体协作客户端与自托管中继套件**

<p>
  <a href="https://testflight.apple.com/join/XZb7qEkk"><img src="https://img.shields.io/badge/TestFlight-Join%20Public%20Beta-0D96F6?logo=apple&logoColor=white" alt="Join TestFlight Public Beta" /></a>
  <a href="https://github.com/stonecccc/luna-agent/actions/workflows/privacy-secret-guard.yml"><img src="https://img.shields.io/github/actions/workflow/status/stonecccc/luna-agent/privacy-secret-guard.yml?branch=main&label=Privacy%20Guard&logo=github" alt="Privacy Guard" /></a>
  <a href="https://github.com/stonecccc/luna-agent/actions/workflows/ci-lint.yml"><img src="https://img.shields.io/github/actions/workflow/status/stonecccc/luna-agent/ci-lint.yml?branch=main&label=CI%20Lint&logo=github" alt="CI Lint" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
  <img src="https://img.shields.io/badge/Platforms-iOS%20%7C%20iPadOS%20%7C%20macOS%20%7C%20watchOS-000000?logo=apple" alt="Apple Platforms" />
  <img src="https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.10+" />
</p>

<p>
  <a href="https://testflight.apple.com/join/XZb7qEkk"><strong>Join TestFlight Beta / 加入公测</strong></a> · <a href="#english">English</a> · <a href="#core-features">Core Features</a> · <a href="#简体中文">简体中文</a> · <a href="#核心特色">核心特色</a> · <a href="docs/self-hosting.md">Self-Hosting</a> · <a href="docs/pairing-and-relay.md">Pairing &amp; Relay</a>
</p>

</div>

---

<p align="center">
  <img src="docs/images/feature-04-ecosystem.png" alt="Luna Agent Multi-Platform Ecosystem — Mac, iPad, iPhone & Apple Watch" width="100%" />
</p>

## Architecture / 系统架构

```mermaid
flowchart LR
  subgraph Apple["Apple Native Clients"]
    IOS["iPhone / iPad<br/>SwiftUI"]
    MAC["macOS Workbench<br/>Desktop Bridge"]
    WATCH["Apple Watch<br/>Voice & Alerts"]
  end

  subgraph Transport["E2EE + TLS Transport"]
    RELAY["Zero-Knowledge Blind Relay<br/>CryptoKit X25519 + AES-256-GCM (PFS)"]
    SSE["HTTPS / SSE<br/>TLS Transport + Keychain Auth"]
  end

  subgraph Host["Self-Hosted Backend"]
    GW["Agent Gateway<br/>OpenMausBot / Multi-Agent"]
    DB["PostgreSQL 17<br/>Tasks & Uploads"]
  end

  IOS <--> RELAY
  MAC <--> RELAY
  WATCH <--> IOS
  IOS <--> SSE
  MAC <--> SSE
  SSE <--> GW
  GW <--> DB
```

---

<a id="english"></a>

## English

**Luna Agent** is a native SwiftUI client suite for **iOS, iPadOS, macOS, and watchOS**, paired with a self-hostable zero-knowledge relay and backend stack protected by **true end-to-end encryption (E2EE: Apple CryptoKit X25519 + HKDF-SHA256 + AES-256-GCM with QR-pinned identity & perfect forward secrecy, blind relay forwarding) + TLS/HTTPS/WSS transport encryption** and local Keychain authentication. Built for orchestrating multiple AI agents, task boards, automation rules, and rich interactive workflows directly from Apple devices.

<a id="core-features"></a>

### Core Features

| Pillar | What It Solves | Key Capabilities |
|---|---|---|
| **Personal Assistant** | One front door for daily life & work | One-sentence delegation, Apple Health daily score & trends, one-tap confirmation cards, context-aware views |
| **Multi-Agent Team** | Parallel specialist execution without chaos | Lead orchestrator + specialist agents, isolated clean contexts, fast-path answers & parallel complex delivery |
| **Kanban & Collaboration Hub** | Full visibility and effortless sign-off | Global live task board, highlighted pending approvals, in-task interactive cards, automatic wrap-up & archive |

#### 1. Personal Assistant

<p align="center">
  <img src="docs/images/feature-01-assistant.png" alt="Personal Assistant & One-Tap Confirmation Cards" width="100%" />
</p>

- **Single Default Front Door**: Delegate daily Q&A, to-do tracking, and personal health check-ins in one sentence — no jumping across scattered tools.
- **Apple Health Daily Score & Insights**: Connects directly to Apple Health metrics to generate a daily health score and clear, plain-language trend summaries.
- **Interactive Confirmation Cards**: Approve plans, pick options, or confirm actions with a single tap — zero repetitive typing on mobile.
- **Context-Aware Workspaces**: Automatically surfaces dedicated views tailored to the active scenario, keeping the interface focused and clutter-free.

#### 2. Multi-Agent Team

<p align="center">
  <img src="docs/images/feature-02-team.png" alt="Multi-Agent Collaboration Team" width="100%" />
</p>

- **Lead Orchestrator + Specialist Agents**: A coordinator triages requests and dispatches specialized agents (engineering, design, research, video production, operations, and more) in parallel on demand.
- **Isolated, Clean Contexts**: Each agent operates in its own clean context window and workspace so parallel workstreams never cross-talk or pollute one another.
- **Fast-Path Simplicity, Parallel Depth**: Simple questions return directly within seconds, while complex multi-step projects fan out across specialists and converge cleanly back to your single front-door thread.

#### 3. Kanban & Collaboration Hub

<p align="center">
  <img src="docs/images/feature-03-kanban.png" alt="Kanban Task Board & Live Collaboration Sandbox" width="100%" />
</p>

- **Global Task Board & Live Sandbox**: Monitor every agent's real-time progress, step-by-step execution plan, and deliverables from one unified collaboration board.
- **Spotlight on Pending Approvals**: Items waiting for your decision are aggregated prominently so critical sign-offs never get buried in chat history.
- **In-Task One-Tap Sign-Off & Auto-Archive**: Each task detail page embeds interactive confirmation cards for instant approval, and completed jobs automatically close out and archive.

### Multi-Platform Sync & Technical Highlights

<p align="center">
  <img src="docs/images/feature-04-ecosystem.png" alt="Native Apple Ecosystem — Mac, iPad, iPhone & Apple Watch Sync" width="100%" />
</p>

- **Native Apple Ecosystem**: Multi-agent inbox, collaborative task boards, interactive widget cards, rich Markdown/chart rendering, macOS desktop workbench, and standalone Apple Watch voice capture.
- **Open Agent Gateway**: Connects to self-hosted agent gateways (such as OpenMausBot) with real-time SSE streaming, SWR local caching, and multi-provider model management.
- **True End-to-End Encryption (E2EE) + TLS**: Application-layer E2EE built on native Apple **CryptoKit** (`X25519` + `HKDF-SHA256` + `AES-256-GCM`) with QR-pinned identity keys and per-session ephemeral perfect forward secrecy (PFS), layered over TLS/HTTPS/WSS (or Tailscale) transport encryption. The stateless self-hosted relay (`Relay/`) performs zero-knowledge blind forwarding with zero message logs, while credentials stay in the local Apple Keychain.
- **One-Command Self-Hosting**: Docker Compose stack (`deploy/selfhost/`) with PostgreSQL 17, Caddy auto-HTTPS, Nginx, or Cloudflare Tunnel templates.

### Join Public Beta (TestFlight)

Want to try Luna Agent right away without building from source? Join the official Apple TestFlight public beta:

- **TestFlight Public Link**: <https://testflight.apple.com/join/XZb7qEkk>
- **How to join**: Install [Apple TestFlight](https://apps.apple.com/app/testflight/id899247664) on your iPhone, iPad, or Mac, then open the link above to install and receive automatic beta updates.

### Quick Start

**1. Build Apple Apps (Xcode 16+)**
1. Open `PiLink.xcodeproj` in Xcode 16 or newer.
2. Select your Apple Developer Team under **Signing & Capabilities** and adjust the Bundle Identifier (`app.lunaagent.client.*` by default).
3. Run on your iPhone, iPad, Mac, or Apple Watch, then enter your server URL or scan the pairing QR code in **Settings**.

**2. Self-Host Backend (Optional)**
```bash
cd deploy/selfhost
cp .env.example .env   # Edit domain & secrets
docker compose up -d
```

### Documentation

| Document | Description |
|---|---|
| [`docs/self-hosting.md`](docs/self-hosting.md) | Docker Compose deployment, reverse proxy, master keys & backups |
| [`docs/pairing-and-relay.md`](docs/pairing-and-relay.md) | E2EE (X25519 + HKDF-SHA256 + AES-256-GCM), pairing & blind Relay protocol v1 |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | Local dev workflow, Conventional Commits & PR checklist |
| [`SECURITY.md`](SECURITY.md) | Vulnerability reporting & zero-privacy guardrails |
| [`CHANGELOG.md`](CHANGELOG.md) | Release history and notable changes |

---

<a id="简体中文"></a>

## 简体中文

**Luna Agent** 是一套原生 Apple 全平台（**iOS / iPadOS / macOS / watchOS**）AI 智能体协作客户端与配套中继/自托管套件，支持多 Agent 对话、协作看板、交互式卡片、自动化触发规则、模型供应商管理，内置**真实端到端加密（E2EE：Apple 原生 CryptoKit X25519 + HKDF-SHA256 + AES-256-GCM，配对钉死 + 前向保密，Relay 零知盲转发）+ TLS/HTTPS/WSS 传输加密**与本地 Keychain 鉴权。

<a id="核心特色"></a>

### 核心特色

| 核心板块 | 解决什么问题 | 关键能力 |
|---|---|---|
| **个人助理** | 告别多端切换，一个入口管日常 | 一句话交代、Apple Health 每日健康打分与趋势解读、交互式一键确认卡片、按场景浮现专属界面 |
| **多机器人协作团队** | 复杂任务并行提效、不互相干扰 | 总管分诊 + 多专职 Agent 协同、独立干净上下文、简单任务 10 秒直出 / 复杂任务自动拆解并行 |
| **看板管理** | 多线推进一目了然、拍板零遗漏 | 全局任务看板与协作态势沙盘、待确认项醒目聚合、详情页内置交互卡片一键拍板、完成后自动收口归档 |

#### 1. 个人助理（Personal Assistant）

<p align="center">
  <img src="docs/images/feature-01-assistant.png" alt="个人助理与一键确认交互卡片" width="100%" />
</p>

- **唯一默认总入口「一句话交代」**：日常问答、待办跟进与个人健康管理一站式直达，不用在多个应用与对话间来回切换。
- **Apple Health 每日健康打分与趋势解读**：原生接入苹果健康指标，自动提炼今日健康评分与直观易懂的趋势建议。
- **交互式确认卡片**：重要选择与确认项支持一键点选，免去手机端反复打字，单手即可快速回应。
- **场景自适应专属工作界面**：根据当前对话场景自动浮现对应的专属视图，专注当下任务、用完即隐。

#### 2. 多机器人协作团队（Multi-Agent Team）

<p align="center">
  <img src="docs/images/feature-02-team.png" alt="多机器人协作团队与独立上下文并行推进" width="100%" />
</p>

- **总管分诊 + 多专职 Agent 并行协同**：由总管按需调度开发、设计、调研、视频、运维等专职智能体分工协作，各展所长。
- **独立干净上下文，互不串台**：每个 Agent 都在各自独立的上下文与工作空间中推进，多线并行绝不互相污染。
- **快慢分层，前台始终清爽**：简单任务 10 秒直出结果；复杂任务自动拆解并由团队并行交付，前台始终保持简洁单入口体验。

#### 3. 看板管理（Kanban & Collaboration Hub）

<p align="center">
  <img src="docs/images/feature-03-kanban.png" alt="全局任务看板与协作态势沙盘" width="100%" />
</p>

- **全局任务看板与多人协作态势沙盘**：实时掌握每个 Agent 的推进进度、计划步骤与阶段性交付成果，全局态势一屏尽览。
- **待确认项醒目聚合**：所有等待你拍板的事项自动汇总高亮，关键卡点绝不会被长对话淹没。
- **详情页一键拍板与自动归档**：任务详情页内置交互确认卡片，点一下即可确认推进；交付完成后自动收口归档，保持看板清爽有序。

### 多端协同与技术亮点

<p align="center">
  <img src="docs/images/feature-04-ecosystem.png" alt="Mac / iPad / iPhone / Apple Watch 四端原生协同" width="100%" />
</p>

- **原生多端体验**：iPhone / iPad 支持多 Agent 收件箱、协作看板、交互式卡片与富文本图表渲染；macOS 提供桌面工作台与本地桥接；Apple Watch 支持独立语音记录与快捷通知。
- **开放智能体底座**：支持对接 OpenMausBot 等自托管 Agent 网关，内置 SSE 实时流式推送、本地 SWR 缓存与多模型供应商管理。
- **真实端到端加密（E2EE）+ TLS 双重保护**：基于 Apple 原生 **CryptoKit** 实现应用层 E2EE（`X25519` + `HKDF-SHA256` + `AES-256-GCM`，扫码配对钉死公钥指纹 + 每次会话临时密钥前向保密 PFS），并叠加 TLS/HTTPS/WSS（或 Tailscale）传输加密；`Relay/` 仅做无状态零知盲转发（不可解密、不落盘聊天记录），凭据保存在本地 Apple Keychain。
- **5 分钟自托管**：`deploy/selfhost/` 提供 Docker Compose、Caddy 自动 HTTPS、Nginx 与 Cloudflare Tunnel 部署模板。

### 加入公测（TestFlight）

不想本地编译、想直接在苹果设备上抢先体验？欢迎加入官方 Apple TestFlight 公开测试：

- **TestFlight 公测链接**：<https://testflight.apple.com/join/XZb7qEkk>
- **加入方式**：在 iPhone、iPad 或 Mac 上安装苹果官方 [TestFlight](https://apps.apple.com/app/testflight/id899247664) App，点击上方链接即可一键安装并自动接收公测更新。

### 快速开始

**1. Xcode 编译运行（iOS / macOS / watchOS）**
1. 用 Xcode 16+ 打开 `PiLink.xcodeproj`。
2. 在各 Target 的 **Signing & Capabilities** 选择你自己的 Apple Developer Team，按需修改 Bundle Identifier（默认占位 `app.lunaagent.client.*`）。
3. 选择目标设备编译运行，首次打开后在「设置」填写自托管服务端地址或扫码配对即可。

**2. 自托管服务端（可选）**
```bash
cd deploy/selfhost
cp .env.example .env   # 按说明填写域名与密钥
docker compose up -d
```

详细部署、配对协议与安全说明请查阅：
- 私有化部署完整指南：[`docs/self-hosting.md`](docs/self-hosting.md)
- 设备配对与自托管中继协议：[`docs/pairing-and-relay.md`](docs/pairing-and-relay.md)
- 贡献指南与安全政策：[`CONTRIBUTING.md`](CONTRIBUTING.md) · [`SECURITY.md`](SECURITY.md)

---

## License

Released under the [MIT License](LICENSE).
