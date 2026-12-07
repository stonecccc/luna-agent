# AGENTS.md

Guidance for AI coding assistants working in the **Luna Agent** repository.

## Repository Map

- `PiLink.xcodeproj/` — Xcode project covering iOS, iPadOS, macOS, and watchOS targets.
- `Sources/` — Shared SwiftUI views, stores, networking, device pairing, and platform features.
- `Watch/` — Standalone watchOS app sources and resources.
- `Phone/` — iOS/iPadOS platform entry points.
- `Info/` — Platform `Info.plist` and entitlements.
- `Relay/` — Lightweight Node.js (>=22) WebSocket rendezvous relay (`npm test` runs unit tests).
- `deploy/selfhost/` — Docker Compose, Caddy, Nginx, and Cloudflare Tunnel self-host templates.
- `Scripts/` — Pairing, configuration, and repository guard scripts.
- `.github/` — CI workflows, issue/PR templates, Dependabot, and release note rules.

## Hard Rules (Never Violate)

1. **Zero Secrets & Zero Personal Data:** Never commit API keys, tokens, signing certificates (`.p12`, `.mobileprovision`, `.key`, `.pem`), `.env` files, personal Apple Developer Team IDs (`DEVELOPMENT_TEAM` must remain `""`), private domains, internal LAN/Tailscale IPs (`192.168.x.x`, `100.64-127.x.x`), or hardcoded local `/Users/<name>/` paths. Commit with a GitHub `noreply` email.
2. **Dual-Layer Guards Before Commit & Merge:** Always run `python3 Scripts/check_privacy_guard.py --repo` and `gitleaks detect --source . --redact` (enforced by local `pre-commit` and cloud `Privacy & Secret Scan` CI).
3. **Code Review Policy (`agy` Only, No Codex):** Use **agy (Antigravity)** for PR code review. Never enable, configure, or rely on Codex code review for this repository.
4. **Protected `main` via PR:** Never push directly to `main`. Always open a feature-branch PR and merge only after `agy` review and both required cloud CI checks (`Privacy & Secret Scan` and `Compose, Scripts & Relay Tests`) are green.
5. **Release Discipline:** Routine updates merge into `main`; formal version tags and public GitHub Releases require explicit maintainer approval.
6. **Minimal Workflow Permissions:** Every GitHub Actions workflow must declare explicit minimal `permissions:` (default `contents: read`).
7. **Conventional Commits:** Use `feat:`, `fix:`, `perf:`, `refactor:`, `docs:`, `ci:`, or `chore:` prefixes.
8. **No Build Artifacts:** Never commit `Build/out/`, `DerivedData/`, `*.ipa`, `*.xcarchive`, or `node_modules/`.
