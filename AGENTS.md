# AGENTS.md

Guidance for AI coding assistants working in the **Luna Agent** repository.

## Repository Map

- `PiLink.xcodeproj/` — Xcode project covering iOS, iPadOS, macOS, and watchOS targets.
- `Sources/` — Shared SwiftUI views, stores, networking, E2EE pairing, and platform features.
- `Watch/` — Standalone watchOS app sources and resources.
- `Phone/` — iOS/iPadOS platform entry points.
- `Info/` — Platform `Info.plist` and entitlements.
- `Relay/` — Lightweight Node.js (>=22) WebSocket rendezvous relay (`npm test` runs unit tests).
- `deploy/selfhost/` — Docker Compose, Caddy, Nginx, and Cloudflare Tunnel self-host templates.
- `Scripts/` — Pairing, configuration, and repository guard scripts.
- `.github/` — CI workflows, issue/PR templates, Dependabot, and release note rules.

## Hard Rules (Never Violate)

1. **Zero Secrets & Zero Personal Data:** Never commit API keys, tokens, signing certificates (`.p12`, `.mobileprovision`, `.key`, `.pem`), `.env` files, private domains, internal LAN/Tailscale IPs (`192.168.x.x`, `100.64-127.x.x`), or hardcoded local `/Users/<name>/` paths.
2. **Run Guards Before Commit:** Always run `python3 Scripts/check_privacy_guard.py --repo` and `gitleaks detect --source . --redact` before committing or pushing.
3. **Minimal Workflow Permissions:** Every GitHub Actions workflow must declare explicit minimal `permissions:` (default `contents: read`).
4. **Conventional Commits:** Use `feat:`, `fix:`, `perf:`, `refactor:`, `docs:`, `ci:`, or `chore:` prefixes.
5. **No Build Artifacts:** Never commit `Build/out/`, `DerivedData/`, `*.ipa`, `*.xcarchive`, or `node_modules/`.
