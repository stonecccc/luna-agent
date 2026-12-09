# Luna Agent macOS Direct (Phase 1)

Phase 1 delivers the non-sandboxed macOS Direct `.dmg` skeleton, verified embedded official static Node.js v24 LTS runtime, and four-zone in-place safe probing without affecting iOS/iPadOS/watchOS or Mac App Store targets.

## Four-Zone Physical Isolation

1. **App Shell (Read-Only Bundle)**: `Luna Agent.app/Contents/Resources/runtime/node/` (official static Node.js v24 LTS, verified via SHA-256 and `otool -L` zero external dylib gate).
2. **Runtime Hot-Update Area (A/B Slots)**: `~/Library/Application Support/LunaAgent/runtime/{slots,current}`.
3. **Sacred User Data Area**: `~/Library/Application Support/LunaAgent/data/` (plus read-only in-place detection of `~/.openmausbot` without moving or modifying existing data).
4. **Upgrade Safety Vault**: `~/Library/Application Support/LunaAgent/backups/`.

## In-Place Safe Probing (`LunaEngineSupervisor`)

On launch in non-sandboxed Direct mode, `LunaEngineSupervisor` performs a non-destructive read-only probe:
- If an external local engine is already healthy on port `8799`, Luna enters `.observingExternal` and **never** hijacks port `8799`, spawns a duplicate process, or touches `~/.openmausbot`.
- If port `8799` is idle, Luna verifies the embedded static Node v24 executable (including `node:sqlite`) and enters `.readyToManage` for Phase 2 A/B slot hosting.

## Build, Sign & Notarize `.dmg`

### Production (Developer ID + Hardened Runtime + Apple Notarization)

Prerequisite (one-time, Account Holder): create a `Developer ID Application` certificate in Xcode (`Settings -> Accounts -> Manage Certificates -> '+' -> Developer ID Application`).

```bash
Build/release_mac_direct_dmg.sh --notarize
```

### Local Verification (No Developer ID Certificate Yet)

```bash
Build/release_mac_direct_dmg.sh --allow-local-sign
```

## Verification Tests

```bash
# Python runtime packer & dylib gate tests
PYTHONPATH=Build python3 -m unittest Build/test_prepare_node_runtime.py Build/test_home_paths.py

# Swift Phase 1 four-zone + safe probing tests
swiftc -parse-as-library -target arm64-apple-macosx14.0 \
  Sources/Core/Engine/LunaStandalonePaths.swift \
  Sources/Core/Engine/LunaEngineSupervisor.swift \
  Scripts/test_standalone_engine_phase1.swift \
  -o /tmp/test_standalone_engine_phase1 && /tmp/test_standalone_engine_phase1
```
