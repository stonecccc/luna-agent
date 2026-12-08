# AGENTS.md

Guidance for AI coding assistants working in the **Luna Agent** repository.

## Repository Map

- `PiLink.xcodeproj/` — Xcode project covering iOS, iPadOS, macOS, and watchOS targets.
- `Packages/LunaCore/` — Shared SwiftPM core package (`LunaCore`, `LunaConnectKit`) and unit tests.
- `Sources/` — Shared SwiftUI views, stores, networking, device pairing, and platform features.
- `Watch/` — Standalone watchOS app sources and resources.
- `Phone/` — iOS/iPadOS platform entry points.
- `Info/` — Platform `Info.plist` and entitlements.
- `Relay/` — Lightweight Node.js (>=22) WebSocket rendezvous relay (`npm test` runs unit tests).
- `deploy/selfhost/` — Docker Compose, Caddy, Nginx, and Cloudflare Tunnel self-host templates.
- `Scripts/` — Pairing, configuration, privacy guard, and one-shot verification (`Scripts/verify.sh`).
- `.github/` — CI workflows, issue/PR templates, Dependabot, and release note rules.

## One-Shot Verification Gate (Mandatory Before Review)

```bash
./Scripts/verify.sh
```

- Runs: `Scripts/check_privacy_guard.py --repo` + `gitleaks` + `Relay` unit tests + `Packages/LunaCore` SwiftPM tests (`swift test`).
- **Do not submit for review or open a PR until `./Scripts/verify.sh` exits `0`.**
- **AI-TDD for Bug Fixes (Red → Green):** Add a failing regression test reproducing the bug before fixing production code; never delete or weaken existing tests to make checks pass.

## Hard Rules (Never Violate)

1. **Zero Secrets & Zero Personal Data:** Never commit API keys, tokens, signing certificates (`.p12`, `.mobileprovision`, `.key`, `.pem`), `.env` files, personal Apple Developer Team IDs (`DEVELOPMENT_TEAM` must remain `""`), private domains, internal LAN/Tailscale IPs (`192.168.x.x`, `100.64-127.x.x`), or hardcoded local `/Users/<name>/` paths. Commit with a GitHub `noreply` email.
2. **Dual-Layer Guards Before Commit & Merge:** Always pass `./Scripts/verify.sh` locally and cloud `Privacy & Secret Scan` CI.
3. **Code Review Policy:** Use independent heterogeneous code review (never enable or configure Codex code review for this repository).
4. **Protected `main` via PR & Worktree Isolation:** Never edit feature code directly on `main` or push directly to `main`. Develop in an isolated worktree/feature branch, open a PR, and merge only after independent review and all required cloud CI checks are green.
5. **Release Discipline:** Routine updates merge into `main`; formal SemVer tags (`vX.Y.Z`) and public GitHub Releases require explicit maintainer approval.
6. **Minimal Workflow Permissions:** Every GitHub Actions workflow must declare explicit minimal `permissions:` (default `contents: read`).
7. **Conventional Commits:** Use `feat:`, `fix:`, `perf:`, `refactor:`, `docs:`, `ci:`, or `chore:` prefixes.
8. **No Build Artifacts:** Never commit `Build/out/`, `DerivedData/`, `.build/`, `*.ipa`, `*.xcarchive`, or `node_modules/`.
9. **3-Strike Circuit Breaker:** If the same build/test failure persists after 3 fix attempts, stop immediately and report the blocker and root-cause hypothesis instead of looping.
