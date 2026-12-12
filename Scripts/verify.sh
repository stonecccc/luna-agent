#!/usr/bin/env bash
# Luna Agent one-shot verification gate (must exit 0 before code review / PR)
# Usage:
#   ./Scripts/verify.sh                     # Full gate (privacy, gitleaks, semgrep, unit tests)
#   ./Scripts/verify.sh --staged            # Fast incremental gate on staged files
#   ./Scripts/verify.sh --staged --fix      # Auto-format staged files, then run incremental gate
#   ./Scripts/verify.sh --staged --no-test  # Skip unit tests (for git pre-commit hooks)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

MODE="full"
AUTO_FIX=0
RUN_TESTS=1

for arg in "$@"; do
  case "$arg" in
    --staged) MODE="staged" ;;
    --fix) AUTO_FIX=1 ;;
    --no-test) RUN_TESTS=0 ;;
    -h|--help)
      sed -n '2,7p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

collect_staged_files() {
  git diff --cached --name-only --diff-filter=ACMR 2>/dev/null || true
}

run_swift_checks() {
  local files=("$@")
  [[ ${#files[@]} -eq 0 ]] && return 0

  if command -v swiftformat >/dev/null 2>&1; then
    if [[ $AUTO_FIX -eq 1 ]]; then
      swiftformat "${files[@]}" --config .swiftformat
    else
      swiftformat "${files[@]}" --config .swiftformat --lint
    fi
  else
    echo "⚠️ swiftformat not installed; skipping Swift formatting check"
  fi

  local lint_targets=()
  for f in "${files[@]}"; do
    case "$f" in
      Packages/LunaCore/Tests/*|Scripts/*) continue ;;
      *) lint_targets+=("$f") ;;
    esac
  done

  if [[ ${#lint_targets[@]} -gt 0 ]]; then
    if command -v swiftlint >/dev/null 2>&1; then
      swiftlint lint --strict --quiet --config .swiftlint-strict.yml "${lint_targets[@]}"
    else
      echo "⚠️ swiftlint not installed; skipping incremental SwiftLint"
    fi
  fi
}

run_js_checks() {
  local files=("$@")
  [[ ${#files[@]} -eq 0 ]] && return 0

  if command -v biome >/dev/null 2>&1; then
    if [[ $AUTO_FIX -eq 1 ]]; then
      biome check --write --no-errors-on-unmatched "${files[@]}"
    else
      biome check --no-errors-on-unmatched "${files[@]}"
    fi
  else
    echo "⚠️ biome not installed; skipping JS/TS check"
  fi
}

run_py_checks() {
  local files=("$@")
  [[ ${#files[@]} -eq 0 ]] && return 0

  if command -v ruff >/dev/null 2>&1; then
    if [[ $AUTO_FIX -eq 1 ]]; then
      ruff check --no-cache --fix "${files[@]}"
      ruff format --no-cache "${files[@]}"
    else
      ruff check --no-cache "${files[@]}"
      ruff format --no-cache --check "${files[@]}"
    fi
  else
    echo "⚠️ ruff not installed; skipping Python check"
  fi
}

run_semgrep_scan() {
  local targets=("$@")
  local rules_file="${LUNA_SEMGREP_CONFIG:-Scripts/semgrep-rules.yml}"
  [[ ! -f "$rules_file" ]] && return 0

  if ! command -v semgrep >/dev/null 2>&1; then
    echo "⚠️ semgrep not installed; skipping static security scan"
    return 0
  fi

  if [[ ${#targets[@]} -eq 0 ]]; then
    return 0
  fi

  semgrep scan --config "$rules_file" --error --quiet --metrics=off "${targets[@]}"
}

if [[ "$MODE" == "staged" ]]; then
  STAGED_LIST=()
  while IFS= read -r line; do
    [[ -n "$line" && -f "$line" ]] && STAGED_LIST+=("$line")
  done < <(collect_staged_files)

  SWIFT_FILES=()
  JS_FILES=()
  PY_FILES=()
  SEMGREP_FILES=()
  TOUCHED_RELAY=0
  TOUCHED_LUNACORE=0

  for f in "${STAGED_LIST[@]+"${STAGED_LIST[@]}"}"; do
    case "$f" in
      *.swift) SWIFT_FILES+=("$f"); SEMGREP_FILES+=("$f") ;;
      *.js|*.mjs|*.cjs|*.ts|*.tsx|*.jsx) JS_FILES+=("$f"); SEMGREP_FILES+=("$f") ;;
      *.py) PY_FILES+=("$f"); SEMGREP_FILES+=("$f") ;;
    esac
    [[ "$f" == Relay/* ]] && TOUCHED_RELAY=1
    [[ "$f" == Packages/LunaCore/* ]] && TOUCHED_LUNACORE=1
  done

  echo "▶ [1/6] Incremental format & strict lint (${#STAGED_LIST[@]} staged file(s))..."
  if [[ ${#STAGED_LIST[@]} -eq 0 ]]; then
    echo "ℹ️ No staged files; running lightweight security & privacy checks only."
  else
    run_swift_checks "${SWIFT_FILES[@]+"${SWIFT_FILES[@]}"}"
    run_js_checks "${JS_FILES[@]+"${JS_FILES[@]}"}"
    run_py_checks "${PY_FILES[@]+"${PY_FILES[@]}"}"
  fi

  echo "▶ [2/6] Monolith file-length ratchet..."
  python3 Scripts/check_diff_ratchet.py --staged

  echo "▶ [3/6] Static security & AI-slop scan (semgrep)..."
  run_semgrep_scan "${SEMGREP_FILES[@]+"${SEMGREP_FILES[@]}"}"

  echo "▶ [4/6] Privacy guard scan..."
  python3 Scripts/check_privacy_guard.py --repo

  echo "▶ [5/6] Secret scan (gitleaks)..."
  if command -v gitleaks >/dev/null 2>&1; then
    if [[ ${#STAGED_LIST[@]} -gt 0 ]]; then
      gitleaks protect --staged --redact
    else
      gitleaks detect --source . --redact --no-git
    fi
  else
    echo "⚠️ gitleaks not installed; skipping secret scan"
  fi

  echo "▶ [6/6] Targeted unit tests..."
  if [[ $RUN_TESTS -eq 0 ]]; then
    echo "⏭️ Unit tests skipped (--no-test)"
  else
    if [[ $TOUCHED_RELAY -eq 1 ]]; then
      npm --prefix Relay test
    else
      echo "⏭️ Relay untouched; skipping Relay unit tests"
    fi
    if [[ $TOUCHED_LUNACORE -eq 1 ]]; then
      swift test --package-path Packages/LunaCore
    else
      echo "⏭️ Packages/LunaCore untouched; skipping LunaCore SwiftPM tests"
    fi
  fi

  echo "✅ Luna Agent incremental verification gate passed!"
  exit 0
fi

# --- Full verification gate (default) ---
echo "▶ [1/5] Privacy guard scan..."
python3 Scripts/check_privacy_guard.py --repo

echo "▶ [2/5] Secret scan (gitleaks)..."
if command -v gitleaks >/dev/null 2>&1; then
  gitleaks detect --source . --redact --no-git
else
  echo "⚠️ gitleaks not installed; install gitleaks to enable local secret scan"
fi

echo "▶ [3/5] Static security & AI-slop scan (semgrep)..."
run_semgrep_scan Sources Watch Phone Relay Scripts

echo "▶ [4/5] Relay unit tests..."
npm --prefix Relay test

echo "▶ [5/5] LunaCore SwiftPM unit tests..."
swift test --package-path Packages/LunaCore

echo "✅ Luna Agent verification gate passed!"
