#!/usr/bin/env bash
# Luna Agent one-shot verification gate (must exit 0 before code review / PR)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "▶ [1/4] Privacy guard scan..."
python3 Scripts/check_privacy_guard.py --repo

echo "▶ [2/4] Secret scan (gitleaks)..."
if command -v gitleaks >/dev/null 2>&1; then
  gitleaks detect --source . --redact --no-git
else
  echo "⚠️ gitleaks not installed; install gitleaks to enable local secret scan"
fi

echo "▶ [3/4] Relay unit tests..."
npm --prefix Relay test

echo "▶ [4/4] LunaCore SwiftPM unit tests..."
swift test --package-path Packages/LunaCore

echo "✅ Luna Agent verification gate passed!"
