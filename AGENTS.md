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
./Scripts/verify.sh --staged         # Fast incremental gate (format/lint/ratchet/semgrep/privacy/gitleaks + targeted tests)
./Scripts/verify.sh --staged --fix   # Auto-format staged Swift/JS/Python files, then verify
./Scripts/verify.sh                  # Full gate (privacy + gitleaks + semgrep + Relay & LunaCore unit tests)
```

- **Do not submit for review or open a PR until `./Scripts/verify.sh` exits `0`.**
- **AI-TDD for Bug Fixes (Red → Green):** Add a failing regression test reproducing the bug before fixing production code; never delete or weaken existing tests to make checks pass.

## Code Quality Redlines (Enforced Incrementally)

1. **File & Function Size Limits:** New source files should stay `<= 400` lines (hard limit `600` lines); functions `<= 50` lines (hard limit `60`), nesting `<= 3` levels, cyclomatic complexity `<= 10`.
2. **Monolith Shrink-Only Ratchet:** Legacy files `> 600` lines must never grow net lines; extract new features or helpers into dedicated `+Extension.swift` or separate module files.
3. **Smallest Diff Radius:** Touch only code directly required by the task; never opportunistically reformat or refactor unrelated files.
4. **Explicit Error Handling:** Never write empty `catch {}`, bare `except: pass`, `try!`, or `as!` in production code; always log, handle, or propagate errors explicitly.
5. **Pre-Commit Gate:** Run `./Scripts/verify.sh --staged` (and `./Scripts/verify.sh` before PR/review) with real exit code `0`.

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
