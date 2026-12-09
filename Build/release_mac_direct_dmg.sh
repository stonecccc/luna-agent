#!/usr/bin/env bash
set -euo pipefail

# Luna Agent macOS Direct (Non-sandboxed Standalone .dmg) Build, Sign & Notarize Pipeline
# Phase 1: Developer ID + Hardened Runtime + Embedded Official Static Node.js v24 LTS
#
# Does NOT modify iOS/iPadOS/watchOS or Mac App Store sandbox targets.
#
# Usage:
#   Build/release_mac_direct_dmg.sh [--arch arm64|x64] [--node-version v24.23.0] [--notarize] [--allow-local-sign] [--output-dir DIR]

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ARCH="$(uname -m)"
if [ "$ARCH" = "x86_64" ]; then ARCH="x64"; fi
NODE_VERSION="${LUNA_NODE_VERSION:-v24.23.0}"
DO_NOTARIZE=0
ALLOW_LOCAL_SIGN=0
OUTPUT_DIR="${LUNA_DIRECT_OUT_DIR:-$ROOT_DIR/Build/out/mac-direct}"
SIGN_IDENTITY="${LUNA_DEVELOPER_ID_SIGN_IDENTITY:-}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --arch) ARCH="$2"; shift 2 ;;
    --node-version) NODE_VERSION="$2"; shift 2 ;;
    --notarize) DO_NOTARIZE=1; shift ;;
    --allow-local-sign) ALLOW_LOCAL_SIGN=1; shift ;;
    --output-dir) OUTPUT_DIR="$2"; shift 2 ;;
    --sign-identity) SIGN_IDENTITY="$2"; shift 2 ;;
    -h|--help)
      sed -n '3,12p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

XCODE_ARCH="$ARCH"
if [ "$ARCH" = "x64" ]; then XCODE_ARCH="x86_64"; fi

BUILD_NUM="$(grep -m1 'CURRENT_PROJECT_VERSION =' PiLink.xcodeproj/project.pbxproj | sed -E 's/.*= ([0-9]+);/\1/')"
MARKETING_VER="$(grep -m1 'MARKETING_VERSION =' PiLink.xcodeproj/project.pbxproj | sed -E 's/.*= ([^;]+);/\1/' | tr -d '[:space:]')"

echo "=== Luna Agent macOS Direct .dmg Pipeline (v${MARKETING_VER} Build ${BUILD_NUM}, arch=${ARCH}, Node=${NODE_VERSION}) ==="

echo "[1/7] Running repository zero-privacy guard..."
python3 Scripts/check_privacy_guard.py --repo

echo "[2/7] Refreshing Xcode source references..."
python3 Build/sources.py

DERIVED_DIR="/tmp/luna-mac-direct-derived-${ARCH}"
STAGE_DIR="$(mktemp -d /tmp/luna-mac-direct-stage.XXXXXX)"
cleanup() {
  rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

echo "[3/7] Building Release macOS app (unsigned staging build; iOS targets untouched)..."
xcodebuild -project PiLink.xcodeproj \
  -scheme PiLinkMac \
  -configuration Release \
  -destination "platform=macOS,arch=${XCODE_ARCH}" \
  -derivedDataPath "$DERIVED_DIR" \
  CODE_SIGNING_ALLOWED=NO \
  ONLY_ACTIVE_ARCH=YES \
  build > "$STAGE_DIR/xcodebuild-mac-direct.log" 2>&1 || {
    echo "ERROR: xcodebuild failed. Tail of log:" >&2
    tail -n 60 "$STAGE_DIR/xcodebuild-mac-direct.log" >&2
    exit 1
  }

BUILT_APP="$DERIVED_DIR/Build/Products/Release/Luna Agent.app"
if [ ! -d "$BUILT_APP" ]; then
  echo "ERROR: Built app not found at $BUILT_APP" >&2
  exit 1
fi

STAGED_APP="$STAGE_DIR/Luna Agent.app"
ditto "$BUILT_APP" "$STAGED_APP"

# Mark Direct distribution channel in Info.plist
/usr/libexec/PlistBuddy -c "Delete :LunaDistributionChannel" "$STAGED_APP/Contents/Info.plist" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :LunaDistributionChannel string direct" "$STAGED_APP/Contents/Info.plist"

echo "[4/7] Embedding verified official static Node.js ${NODE_VERSION} (${ARCH})..."
EMBEDDED_NODE_DIR="$STAGED_APP/Contents/Resources/runtime/node"
python3 Build/prepare_node_runtime.py \
  --output "$EMBEDDED_NODE_DIR" \
  --version "$NODE_VERSION" \
  --arch "$ARCH"

# Double-check otool -L gate on embedded node binary
if otool -L "$EMBEDDED_NODE_DIR/bin/node" | grep -Eq '(/opt/homebrew|/usr/local)'; then
  echo "ERROR: Embedded node binary links forbidden Homebrew/local dylibs!" >&2
  exit 1
fi

echo "[5/7] Resolving code-signing identity & applying Hardened Runtime..."
SIGN_MODE="developer-id"
if [ -z "$SIGN_IDENTITY" ]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application:/ {print $2; exit}')"
fi

CODESIGN_TIMESTAMP_FLAGS=("--timestamp")
if [ -z "$SIGN_IDENTITY" ]; then
  if [ "$ALLOW_LOCAL_SIGN" -eq 1 ]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development:/ {print $2; exit}')"
    if [ -n "$SIGN_IDENTITY" ]; then
      SIGN_MODE="apple-development-local"
    else
      SIGN_IDENTITY="-"
      SIGN_MODE="adhoc-local"
    fi
    CODESIGN_TIMESTAMP_FLAGS=("--timestamp=none")
    echo "WARNING: No 'Developer ID Application' certificate found in Keychain; using ${SIGN_MODE} (${SIGN_IDENTITY}) because --allow-local-sign was set."
    if [ "$DO_NOTARIZE" -eq 1 ]; then
      echo "ERROR: --notarize requires a 'Developer ID Application' certificate (cannot notarize with ${SIGN_MODE})." >&2
      exit 1
    fi
  else
    echo "ERROR: No 'Developer ID Application' certificate found in Keychain." >&2
    echo "Create one as Account Holder in Xcode -> Settings -> Accounts -> Manage Certificates -> '+' -> Developer ID Application, or re-run with --allow-local-sign for local verification." >&2
    exit 1
  fi
fi

# Sign embedded Node binary with JIT/library-validation Hardened Runtime entitlements
codesign --force --options runtime "${CODESIGN_TIMESTAMP_FLAGS[@]}" \
  --entitlements Info/NodeHelper.entitlements \
  --sign "$SIGN_IDENTITY" \
  "$EMBEDDED_NODE_DIR/bin/node"

# Sign any other embedded Mach-O binaries inside Contents/Frameworks or Contents/PlugIns if present
while IFS= read -r -d '' bin; do
  if file "$bin" | grep -q "Mach-O"; then
    codesign --force --options runtime "${CODESIGN_TIMESTAMP_FLAGS[@]}" \
      --sign "$SIGN_IDENTITY" "$bin"
  fi
done < <(find "$STAGED_APP/Contents/Frameworks" "$STAGED_APP/Contents/PlugIns" -type f -print0 2>/dev/null || true)

# Sign main app bundle with non-sandboxed Direct entitlements + Hardened Runtime
codesign --force --options runtime "${CODESIGN_TIMESTAMP_FLAGS[@]}" \
  --entitlements Info/MacDirect.entitlements \
  --sign "$SIGN_IDENTITY" \
  "$STAGED_APP"

echo "[6/7] Verifying signature, non-sandbox entitlements, and Hardened Runtime Node subprocess..."
codesign --verify --deep --strict --verbose=2 "$STAGED_APP"

APP_ENT="$(codesign -d --entitlements - --xml "$STAGED_APP" 2>/dev/null)"
python3 - "$APP_ENT" <<'PY'
import plistlib, sys
data = sys.argv[1].encode("utf-8")
start = data.find(b"<?xml")
if start < 0:
    raise SystemExit("ERROR: Failed to extract XML entitlements from Direct macOS app")
ent = plistlib.loads(data[start:])
if ent.get("com.apple.security.app-sandbox") is True:
    raise SystemExit("ERROR: Direct macOS app still has com.apple.security.app-sandbox=true!")
print("  App entitlements verified: app-sandbox =", ent.get("com.apple.security.app-sandbox", False))
PY

NODE_ENT="$(codesign -d --entitlements - --xml "$EMBEDDED_NODE_DIR/bin/node" 2>/dev/null)"
python3 - "$NODE_ENT" <<'PY'
import plistlib, sys
data = sys.argv[1].encode("utf-8")
start = data.find(b"<?xml")
if start < 0:
    raise SystemExit("ERROR: Failed to extract XML entitlements from embedded node binary")
ent = plistlib.loads(data[start:])
required = [
    "com.apple.security.cs.allow-jit",
    "com.apple.security.cs.allow-unsigned-executable-memory",
    "com.apple.security.cs.disable-library-validation",
]
for key in required:
    if ent.get(key) is not True:
        raise SystemExit(f"ERROR: Embedded node binary missing required Hardened Runtime entitlement: {key}")
print("  Node entitlements verified:", ", ".join(required))
PY

NODE_PROBE_JSON="$(PATH="/usr/bin:/bin:/usr/sbin:/sbin" "$EMBEDDED_NODE_DIR/bin/node" -e "const s=require('node:sqlite'); const db=new s.DatabaseSync(':memory:'); db.exec('CREATE TABLE t(x INT); INSERT INTO t VALUES (42);'); const row=db.prepare('SELECT x FROM t').get(); console.log(JSON.stringify({version:process.version, sqliteValue:row.x}));")"
echo "  Embedded Node subprocess check: $NODE_PROBE_JSON"
if ! echo "$NODE_PROBE_JSON" | grep -q '"sqliteValue":42'; then
  echo "ERROR: Embedded Node Hardened Runtime subprocess check failed!" >&2
  exit 1
fi

echo "[7/7] Creating draggable macOS .dmg..."
mkdir -p "$OUTPUT_DIR"
DMG_NAME="Luna-Agent-macOS-Direct-${MARKETING_VER}-${BUILD_NUM}-${ARCH}.dmg"
DMG_PATH="$OUTPUT_DIR/$DMG_NAME"
rm -f "$DMG_PATH"

DMG_ROOT="$STAGE_DIR/dmg-root"
mkdir -p "$DMG_ROOT"
ditto "$STAGED_APP" "$DMG_ROOT/Luna Agent.app"
ln -s /Applications "$DMG_ROOT/Applications"

hdiutil create \
  -volname "Luna Agent" \
  -srcfolder "$DMG_ROOT" \
  -ov \
  -format UDZO \
  "$DMG_PATH" > "$STAGE_DIR/hdiutil.log" 2>&1

if [ "$SIGN_MODE" = "developer-id" ]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
fi

if [ "$DO_NOTARIZE" -eq 1 ]; then
  echo "[Notarize] Submitting $DMG_PATH to Apple Notary Service..."
  if [ -n "${LUNA_NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$LUNA_NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
  elif command -v asc >/dev/null 2>&1; then
    asc notarization submit --file "$DMG_PATH" --wait
    asc notarization staple --file "$DMG_PATH" --confirm
    asc notarization validate --file "$DMG_PATH"
  else
    echo "ERROR: Neither LUNA_NOTARY_PROFILE nor asc CLI is available for notarization." >&2
    exit 1
  fi
  spctl -a -vv --type open --context context:primary-signature "$DMG_PATH"
fi

DMG_SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
DMG_SIZE_MB="$(du -m "$DMG_PATH" | awk '{print $1}')"
echo ""
echo "=== SUCCESS ==="
echo "  DMG:        $DMG_PATH (${DMG_SIZE_MB} MB)"
echo "  SHA-256:    $DMG_SHA256"
echo "  Sign Mode:  $SIGN_MODE"
echo "  Notarized:  $DO_NOTARIZE"
