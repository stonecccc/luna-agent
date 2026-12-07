## Summary

<!-- Briefly describe what this PR changes and why. -->

## Type of Change

- [ ] `feat`: New feature
- [ ] `fix`: Bug fix
- [ ] `perf`: Performance improvement
- [ ] `refactor`: Code refactoring
- [ ] `docs`: Documentation update
- [ ] `chore` / `ci`: Build, CI, or maintenance

## Verification

- [ ] Built and verified affected target(s) locally (iOS / macOS / watchOS / Relay)
- [ ] Ran `python3 Scripts/check_privacy_guard.py --repo` with 0 hits
- [ ] Ran `gitleaks detect --source . --redact` with 0 leaks
- [ ] Completed `agy` (Antigravity) code review (Codex code review is disabled by policy)

## Privacy & Security Checklist

- [ ] No API keys, tokens, signing certificates (`.p12`, `.mobileprovision`), or `.env` files included
- [ ] No private domains, internal LAN/Tailscale IPs, or personal identifiers hardcoded
- [ ] Documentation updated if behavior or configuration changed
