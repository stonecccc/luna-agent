#!/usr/bin/env bash
set -euo pipefail

# 兼容入口：已收口至 quickstart.sh（一体化编排：OpenMausBot + Relay + 看板 + PostgreSQL）。
# 保留本脚本仅用于兼容旧文档或自动化脚本调用，自动透传全部参数至 ./quickstart.sh。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
echo "[提示] install.sh 已收口为 quickstart.sh 的兼容入口，正在调用 ./quickstart.sh ..." >&2
exec "${SCRIPT_DIR}/quickstart.sh" "$@"
