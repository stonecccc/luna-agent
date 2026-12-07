# Security Policy

## Supported Versions

Luna Agent is currently under active pre-release development on the `main` branch. Security fixes are applied directly to `main` and included in the next release.

| Version | Supported |
| --- | --- |
| `main` (latest) | Yes |

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues.**

Instead, please report them privately using GitHub's built-in **Security Advisories**:

1. Go to the **Security** tab of this repository.
2. Click **Report a vulnerability** (`https://github.com/stonecccc/luna-agent/security/advisories/new`).
3. Include a clear description, affected platform (iOS / iPadOS / macOS / watchOS / Relay / Self-Host), reproduction steps, and potential impact.

We aim to acknowledge reports within 48 hours and provide an initial remediation plan within 7 days.

## Security & Privacy Commitments

- **Zero Secrets in Source:** Never commit API keys, signing certificates (`.p12`, `.mobileprovision`), `.env` files, or private server addresses.
- **Transport Encryption & Local Keychain Auth:** Client-to-server and relay connections use TLS/HTTPS/WSS (or private Tailscale) transport encryption on self-hosted infrastructure, with access tokens stored in the local Apple Keychain. (Application-layer E2EE is not implemented in the current release.)
- **Automated Guards:** Every push and pull request is scanned by Gitleaks and `Scripts/check_privacy_guard.py`.
