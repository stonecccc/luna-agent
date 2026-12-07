# Code Review Policy / 代码审查规范

> **Repository / 仓库**：`stonecccc/luna-agent`
> **Review Engine / 审查引擎**：`agy` (Antigravity) only — Codex code review is disabled by policy. / 统一使用 `agy`（Antigravity），禁用 Codex。

This document defines the mandatory blocking red lines, hybrid verification workflow, and false-positive exemption list for all pull requests (maintainers, collaborators, and external contributors).

本文件沉淀本仓库 PR 审查的 **5 大阻断红线**、**混合门禁流程**与**误报豁免区**，适用于所有内部维护者、合伙人与外部社区贡献者的 PR。

---

## 1. Five Blocking Red Lines (P0 / P1) · 五大阻断红线

Any violation below **MUST block merge (`REQUEST_CHANGES`)** until fixed and re-verified.
命中任意一条红线**必须阻断合入**，修复并复验通过后方可合并。

### 1.1 Security & Same-Origin Authentication · 安全与同源鉴权
- **No Cross-Origin Bearer Leakage / 严禁跨源泄露 Bearer Token**：Never attach the gateway `Authorization: Bearer` token to arbitrary, third-party, or unverified redirect URLs. Callers must explicitly verify same-origin / `isGatewayURL` (scheme + host + port) before injecting gateway credentials.
- **No Path Traversal / 严禁路径穿越**：Never join untrusted input (URL path, query params, filenames, headers, WebSocket payloads) into filesystem paths (`path.join`, `path.resolve`, `appendingPathComponent`) without canonicalization and strict root-directory prefix verification.
- **Untrusted Input Boundary / 外部输入零信任**：Treat all network payloads, HTML/Markdown, headers, and tool outputs as untrusted data; block command injection, `eval`/`new Function`, XSS, SSRF, and insecure TLS bypasses (`rejectUnauthorized: false`).

### 1.2 Xcode Target & Bundle Resource Integrity · Xcode Target 资源打包完整性
- **Verify `project.pbxproj` Target Membership / 核验 Target 归属**：Whenever `PiLink.xcodeproj/project.pbxproj`, offline web bundles, assets, or platform `Info.plist` files change, verify every resource belongs to the exact intended Target(s) (iOS App vs macOS vs watchOS Extension).
- **Prevent Missing or Misplaced Bundles / 防漏打与误打**：Block changes that omit required runtime assets from the iOS/macOS app bundle (causing blank screens on device) or accidentally bundle heavy phone assets into the watchOS target.

### 1.3 Zero Secrets & Zero Personal Data · 零隐私零密钥
- **Forbidden Secrets & Artifacts / 严禁凭据与证书**：Zero API keys, tokens, private keys, signing certificates (`.p12`, `.mobileprovision`, `.cer`, `.pem`, `.key`), `.env*` files, or build artifacts (`*.ipa`, `*.xcarchive`, `DerivedData/`).
- **Zero Personal Identifiers / 严禁个人隐私信息**：Keep `DEVELOPMENT_TEAM = ""` (empty); zero private domains, internal LAN/Tailscale IPs, hardcoded local user paths, or personal workspace data.
- **Dual-Layer Guard & Author Identity / 双层门禁与邮箱规范**：Must pass both local and cloud `Scripts/check_privacy_guard.py --repo` + `gitleaks`; commits must use a GitHub `noreply` email address.

### 1.4 Backward Compatibility & Concurrency Boundaries · 向后兼容与并发边界
- **State & Protocol Compatibility / 状态与协议兼容**：Do not silently break existing Keychain keys/service names, local cache schemas, pairing QR payloads, E2EE wire formats, or Relay API contracts. Breaking changes require explicit migration or dual-read fallback.
- **Concurrency & Caching Edge Cases / 并发与缓存边界**：Verify Swift `@MainActor` / `Actor` / `Sendable` isolation, task cancellation, streaming chunk ordering (no duplicate/merged bubbles), HTTP `304` / offline cache fallback, and timeout cleanup.

### 1.5 Real Automated Test Coverage · 真实单测覆盖
- **Executable Proof Required / 必须有可执行测试**：Security fixes, core state/protocol changes, and regression bug fixes must include runnable automated tests (`Relay/test/*` or `Scripts/test_*.swift`) with real assertions.
- **No Paper Verification / 禁口头验收**：Do not mark a PR verified based solely on comments, mock stubs, or unexecuted claims.

---

## 2. Hybrid Review Workflow & Noise Control · 审查工作流与噪声控制

1. **Deterministic Tools First / 先工具后 AI**：Run `check_privacy_guard.py`, `gitleaks`, `semgrep`, `SwiftLint`, and unit tests before AI review. Never use AI review to repeat what deterministic linters already enforce.
2. **Find → Verify Gate / 自证反驳门**：Every P0/P1 finding must cite **exact `file:line` + trigger path + concrete impact** after checking upstream/downstream callers. Speculative comments ("might be nil", "consider adding a guard just in case") must be dropped silently.
3. **Strict Noise Cap / 噪声封顶**：Report all verified P0/P1 blockers; cap optional P2 suggestions at **≤ 3 items per review**.

---

## 3. False-Positive Exemption Zone · 误报豁免区

Reviewers (human or AI) **MUST NOT** raise blocking or noisy comments on the following:

1. **No Pure Style or Formatting Nitpicks / 禁评纯风格排版**：Whitespace, indentation, line wrapping, subjective naming, and comment density are governed by `.swiftlint.yml` and deterministic formatters — never raise AI review comments on pure style.
2. **Generated & Lock Files / 锁文件与自动生成文件**：Do not run logic review on `Relay/package-lock.json` or pure documentation formatting updates.
3. **Verified Safe Auth Patterns / 已核验的安全鉴权模式**：
   - `Sources/Core/Network/APIClient.swift` (`APIClient.makeBearerRequest`): centralized request builder; do not flag the helper itself — audit its **callers** for same-origin / gateway URL validation instead.
   - `Sources/Core/Config/LunaConfigModels.swift` (`LunaDirectLLMClient`) and `Sources/Features/PersonalAssistant/Services/LunaWatchDiaryManager.swift`: intentionally send user-configured direct LLM / transcription API keys (not the gateway bearer token) to user-configured provider endpoints.
   - `Sources/Features/Board/Collab/CollabDeliverablesSection.swift` (`fetchImage`): legacy baseline exempted in Semgrep until refactored to `APIClient.makeBearerRequest` with explicit same-origin validation.
   - `Sources/Core/Network/LunaMediaTransferService.swift`: calls that explicitly gate credentials with `isGatewayURL ? token : ""` are compliant.
   - `Scripts/luna-config-cli.mjs`: local maintainer CLI where both target endpoint and dedicated `LUNA_CONFIG_API_TOKEN` are explicitly provided by the operator.
4. **Verified Safe Path Patterns / 已核验的安全路径模式**：
   - `Relay/src/config-api.mjs`: fixed filenames (`tokens.json`, `announcements.json`) and strictly regex-validated `profileId` paths under `storeDir`.
5. **Continuous Learning Loop / 误报学习闭环**：Whenever a reviewer comment is confirmed to be a false positive, append an explicit exemption entry here in a follow-up PR so it never recurs.
