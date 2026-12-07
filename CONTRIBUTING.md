# Contributing to Luna Agent

Thank you for your interest in contributing to **Luna Agent**!

## Development Setup

### Apple Clients (iOS / iPadOS / macOS / watchOS)
1. Open `PiLink.xcodeproj` with Xcode 16+.
2. Configure your own Apple Developer Team under **Signing & Capabilities** (keep bundle identifiers generic in commits).
3. Build and test on simulator or device before opening a PR.

### Relay Server (`Relay/`)
Requires Node.js 22+:
```bash
cd Relay
npm ci
npm test
```

### Self-Host Deployment (`deploy/selfhost/`)
Validate Compose syntax locally:
```bash
POSTGRES_PASSWORD=dev JWT_SECRET=dev_secret PUBLIC_URL=https://luna.example.com \
  docker compose -f deploy/selfhost/docker-compose.yml config --quiet
```

## Commit Convention

We follow [Conventional Commits](https://www.conventionalcommits.org/):

- `feat(scope): ...` — New feature
- `fix(scope): ...` — Bug fix
- `perf(scope): ...` — Performance improvement
- `refactor(scope): ...` — Code refactoring without behavior change
- `docs(scope): ...` — Documentation updates
- `ci(scope): ...` / `chore(scope): ...` — Tooling, CI, or maintenance

## Pre-PR Checklist

Before pushing or opening a pull request, run the privacy and secret checks locally:

```bash
python3 Scripts/check_privacy_guard.py --repo
gitleaks detect --source . --redact
```

- Never commit `.env`, signing assets (`.p12`, `.mobileprovision`, `.key`, `.pem`), or personal/private server details.
- Keep PRs focused and include verification steps in the PR description.

## Maintainer Sync, Code Review & Release Governance

To keep this public repository clean, secure, and continuously up to date, maintainers follow five standing rules:

1. **Continuous Sanitized Sync:** Verified fixes and build updates are synced promptly to this public repository on a feature branch after stripping personal Apple Developer Team IDs (`DEVELOPMENT_TEAM = ""`), local paths, and private infrastructure details, committing with a GitHub `noreply` author email.
2. **AI Code Review Policy (`agy` Only, No Codex):** All pull requests are reviewed with **agy (Antigravity)** before merge (covering logic correctness, concurrency/UI stability, regression risk, and privacy compliance). **Do not enable or configure Codex automated code review** on this repository.
3. **Dual-Layer Privacy & Secret Gate:** Every change must pass both local `pre-commit` hooks (`gitleaks` + `Scripts/check_privacy_guard.py`) and the cloud `Privacy & Secret Scan` CI workflow with zero leaks and zero personal identifiers.
4. **Protected `main` via PR & Dual CI:** Direct pushes to `main` are prohibited. All changes go through feature-branch pull requests and may only merge after `agy` code review and both required cloud CI checks (`Privacy & Secret Scan` and `Compose, Scripts & Relay Tests`) pass green.
5. **Dual-Track Versioning, Automated Changelog & README Policy:**
   - **Dual-Track Versioning:** Public releases use strict 3-part SemVer (`MARKETING_VERSION = X.Y.Z`, Git Tag `vX.Y.Z`, never `-beta` suffixes for App Store Connect compatibility). Internal builds use strictly monotonic `CURRENT_PROJECT_VERSION = YYYYMMDDNN` (incremented on every TestFlight / `.dmg` build without bumping `MARKETING_VERSION`).
   - **Fast/Slow Release Cadence:** Routine PRs merge continuously into `main` (fast track) without cutting Git tags or editing `CHANGELOG.md`. Formal public GitHub Releases (slow track) are cut on a weekly / milestone / P0-hotfix cadence after explicit maintainer sign-off, using `gh release create vX.Y.Z --generate-notes` (powered by `.github/release.yml`) and syncing the release summary back to `CHANGELOG.md` once per release.
   - **README "3 Don'ts, 3 Musts":** Keep version badges dynamic and download links pointed to `/releases/latest` (never hardcode version or build numbers). Do **not** edit `README.md` for routine `fix:`/`perf:`/`refactor:`/`ci:`/`chore:` PRs, TestFlight build bumps, or internal-only changes; **do** update `README.md` in the same PR when installation/pairing commands change, a new user-facing top-level capability launches (minor release), or major UI changes make existing screenshots outdated.
