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
