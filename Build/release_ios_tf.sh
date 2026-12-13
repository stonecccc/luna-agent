#!/usr/bin/env bash
set -euo pipefail

# Luna Agent (PiLinkPhone) 标准化 Release 打包、HealthKit 权限验签与 TestFlight 上传脚本
# 根因防回归：当 archive 使用 CODE_SIGNING_ALLOWED=NO 时，xcarchive 内 .app 未签名，
# 直接 exportArchive 会丢失 Info/Phone.entitlements 中的 com.apple.developer.healthkit。
# 本脚本在 exportArchive 前强制预签嵌入 Phone.entitlements / Watch.entitlements，
# 并在导出 IPA 后通过 codesign -d --entitlements :- 硬校验 HealthKit 权限完整生效。

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

BUILD_NUM="${1:-$(grep -m1 'CURRENT_PROJECT_VERSION =' PiLink.xcodeproj/project.pbxproj | sed -E 's/.*= ([0-9]+);/\1/')}"
OUT_DIR="Build/out/ios-tf"
ARCHIVE_PATH="$OUT_DIR/PiLinkPhone.xcarchive"
IPA_DIR="$OUT_DIR/ipa-${BUILD_NUM}"
IPA_PATH="$IPA_DIR/Luna Agent.ipa"
EXPORT_PLIST="$OUT_DIR/ExportOptions-export.plist"
APP_ID="${LUNA_ASC_APP_ID:?Missing required env var LUNA_ASC_APP_ID (App Store Connect App ID)}"

AUTH_KEY_ARGS=()
if [ -n "${ASC_PRIVATE_KEY_PATH:-}" ] && [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ]; then
  AUTH_KEY_ARGS=(
    -authenticationKeyPath "$ASC_PRIVATE_KEY_PATH"
    -authenticationKeyID "$ASC_KEY_ID"
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"
  )
fi

echo "[0/6] Pre-build public-beta zero-privacy scan (source & resources)..."
python3 Scripts/check_privacy_guard.py --repo

echo "[1/6] Archive Release (Build ${BUILD_NUM})..."
rm -rf "$ARCHIVE_PATH" "$IPA_DIR"
xcodebuild -project PiLink.xcodeproj \
  -scheme PiLinkPhone \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "$ARCHIVE_PATH" \
  CODE_SIGNING_ALLOWED=NO \
  archive > "$OUT_DIR/archive-${BUILD_NUM}.log" 2>&1

echo "[2/6] Embed Phone.entitlements, Watch.entitlements & WatchWidget.entitlements into xcarchive before exportArchive..."
WATCH_APP="$ARCHIVE_PATH/Products/Applications/Luna Agent.app/Watch/LunaWatch.app"
WATCH_WIDGET="$WATCH_APP/PlugIns/LunaWatchWidget.appex"
PHONE_APP="$ARCHIVE_PATH/Products/Applications/Luna Agent.app"
if [ -d "$WATCH_WIDGET" ]; then
  codesign --force --sign - --entitlements Info/WatchWidget.entitlements "$WATCH_WIDGET"
fi
if [ -d "$WATCH_APP" ]; then
  codesign --force --sign - --entitlements Info/Watch.entitlements "$WATCH_APP"
fi
codesign --force --sign - --entitlements Info/Phone.entitlements "$PHONE_APP"

echo "[3/6] Export signed App Store IPA..."
PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH" xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportPath "$IPA_DIR" \
  -exportOptionsPlist "$EXPORT_PLIST" \
  -allowProvisioningUpdates \
  ${AUTH_KEY_ARGS[@]+"${AUTH_KEY_ARGS[@]}"} > "$OUT_DIR/export-${BUILD_NUM}.log" 2>&1

echo "[4/6] Verify exported IPA codesign entitlements (com.apple.developer.healthkit), Info.plist & zero-privacy..."
TMP_VERIFY="$(mktemp -d)"
trap 'rm -rf "$TMP_VERIFY"' EXIT
unzip -q "$IPA_PATH" -d "$TMP_VERIFY"
ENTITLEMENTS_OUT="$(codesign -d --entitlements - --xml "$TMP_VERIFY/Payload/Luna Agent.app" 2>&1)"
echo "$ENTITLEMENTS_OUT"
if ! echo "$ENTITLEMENTS_OUT" | grep -q "com.apple.developer.healthkit"; then
  echo "ERROR: Exported IPA is missing com.apple.developer.healthkit entitlement! Aborting upload." >&2
  exit 1
fi
if ! echo "$ENTITLEMENTS_OUT" | grep -q "com.apple.developer.ubiquity-kvstore-identifier"; then
  echo "ERROR: Exported IPA is missing com.apple.developer.ubiquity-kvstore-identifier entitlement! Aborting upload." >&2
  exit 1
fi
if ! plutil -p "$TMP_VERIFY/Payload/Luna Agent.app/Info.plist" | grep -q "NSHealthShareUsageDescription"; then
  echo "ERROR: Exported IPA Info.plist is missing NSHealthShareUsageDescription! Aborting upload." >&2
  exit 1
fi
if ! plutil -p "$TMP_VERIFY/Payload/Luna Agent.app/Info.plist" | grep -Eq '"NSSupportsLiveActivities" => (1|true)'; then
  echo "ERROR: Exported IPA Info.plist is missing NSSupportsLiveActivities=YES! Aborting upload." >&2
  exit 1
fi
if [ ! -d "$TMP_VERIFY/Payload/Luna Agent.app/PlugIns/LunaLiveActivity.appex" ]; then
  echo "ERROR: Exported IPA is missing PlugIns/LunaLiveActivity.appex! Aborting upload." >&2
  exit 1
fi
WATCH_ENTITLEMENTS_OUT="$(codesign -d --entitlements - --xml "$TMP_VERIFY/Payload/Luna Agent.app/Watch/LunaWatch.app" 2>&1)"
if ! echo "$WATCH_ENTITLEMENTS_OUT" | grep -q "com.apple.developer.healthkit"; then
  echo "ERROR: Exported Watch app is missing com.apple.developer.healthkit entitlement! Aborting upload." >&2
  exit 1
fi
if ! plutil -p "$TMP_VERIFY/Payload/Luna Agent.app/Watch/LunaWatch.app/Info.plist" | grep -q "NSHealthShareUsageDescription"; then
  echo "ERROR: Exported Watch app Info.plist is missing NSHealthShareUsageDescription! Aborting upload." >&2
  exit 1
fi
if ! plutil -p "$TMP_VERIFY/Payload/Luna Agent.app/Watch/LunaWatch.app/Info.plist" | grep -q "NSHealthUpdateUsageDescription"; then
  echo "ERROR: Exported Watch app Info.plist is missing NSHealthUpdateUsageDescription! Aborting upload." >&2
  exit 1
fi
if [ -d "$TMP_VERIFY/Payload/Luna Agent.app/Watch/LunaWatch.app/PlugIns/LunaWatchWidget.appex" ]; then
  if ! echo "$WATCH_ENTITLEMENTS_OUT" | grep -q "group.ai.llmrelay.pilink.watch"; then
    echo "ERROR: Exported Watch app is missing group.ai.llmrelay.pilink.watch App Group entitlement! Aborting upload." >&2
    exit 1
  fi
  WATCH_WIDGET_ENTITLEMENTS_OUT="$(codesign -d --entitlements - --xml "$TMP_VERIFY/Payload/Luna Agent.app/Watch/LunaWatch.app/PlugIns/LunaWatchWidget.appex" 2>&1)"
  if ! echo "$WATCH_WIDGET_ENTITLEMENTS_OUT" | grep -q "group.ai.llmrelay.pilink.watch"; then
    echo "ERROR: Exported Watch Widget is missing group.ai.llmrelay.pilink.watch App Group entitlement! Aborting upload." >&2
    exit 1
  fi
fi
if unzip -l "$IPA_PATH" | grep -q "lifeos-workbench.json"; then
  echo "ERROR: Exported IPA contains private lifeos-workbench.json! Aborting upload." >&2
  exit 1
fi

echo "[5/6] Re-verify repository zero-privacy guard before upload..."
python3 Scripts/check_privacy_guard.py --repo

echo "[6/6] Upload IPA to TestFlight via asc..."
asc builds upload --app "$APP_ID" --ipa "$IPA_PATH" > "$OUT_DIR/upload-${BUILD_NUM}.log" 2>&1
cat "$OUT_DIR/upload-${BUILD_NUM}.log"
