# Changelog

All notable changes to **Luna Agent** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Bilingual documentation suite under `docs/` (`docs/self-hosting.md`, `docs/pairing-and-relay.md`) and upgraded `README.md` with Shields.io status badges, Mermaid architecture diagram, language anchors, and Hero Banner slot.
- Memory & disk SWR local cache for board collaboration feeds and artifacts, plus unified notifications and in-app document reader (synced from Builds 2026120718–2026120722).
- Repository governance foundation: `SECURITY.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, and `AGENTS.md`.
- Automated Privacy & Secret Guard workflow (`.github/workflows/privacy-secret-guard.yml`) powered by Gitleaks and `Scripts/check_privacy_guard.py`.
- CI lint and validation workflow (`.github/workflows/ci-lint.yml`) for self-host Docker Compose, Node scripts, Relay unit tests, and baseline SwiftLint.
- Structured YAML issue templates, PR checklist template, automated release notes config (`.github/release.yml`), and Dependabot configuration.
- Bilingual `README.md`, MIT `LICENSE`, and open-source `.gitignore`.

### Fixed
- **Builds 2026120728–2026120730:** Rendered interactive widgets and fallback quick-confirm bars in task detail views and cleared stale awaiting-reply badges; prevented blank chat scroll jumps after sending images and stabilized image bubble sizing; prevented quote pill wrapping and refined chat reply button layout.
- Hardened `Scripts/check_privacy_guard.py` to catch hardcoded Apple Developer Team IDs and trailing-slash-free macOS user paths.
- Eliminated widget selection black flash, stabilized pending-confirmation scroll jump, and refined board task card grouping/titles.
