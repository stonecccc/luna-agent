#!/usr/bin/env python3
"""Fetch, verify, and stage an official static Node.js v24 LTS runtime for Luna Agent macOS Direct.

Hard guarantees:
1. Downloads ONLY from official nodejs.org (or configurable mirror with official SHASUMS256 verification).
2. Verifies SHA-256 against official SHASUMS256.txt before extraction.
3. Refuses any Node binary that links against /opt/homebrew or /usr/local (otool -L gate).
4. Produces a relocatable directory ready for embedding into Contents/Resources/runtime/node/.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

DEFAULT_NODE_VERSION = os.environ.get("LUNA_NODE_VERSION", "v24.23.0")
DEFAULT_DIST_BASE = os.environ.get("LUNA_NODE_DIST_BASE", "https://nodejs.org/dist")
DEFAULT_CACHE_DIR = Path.home() / "Library/Caches/LunaAgentBuild/node-dist"

ALLOWED_DYLIB_PREFIXES = (
    "/System/Library/",
    "/usr/lib/",
    "@rpath/",
    "@executable_path/",
    "@loader_path/",
)
FORBIDDEN_DYLIB_FRAGMENTS = (
    "/opt/homebrew",
    "/usr/local",
    "/opt/local",
    "/nix/store",
)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download_file(url: str, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    req = urllib.request.Request(url, headers={"User-Agent": "LunaAgentBuild/1.0"})
    with urllib.request.urlopen(req, timeout=180) as resp, tmp.open("wb") as out:
        shutil.copyfileobj(resp, out, length=1024 * 1024)
    tmp.replace(dest)


def fetch_expected_sha256(base_url: str, version: str, archive_name: str, cache_dir: Path) -> str:
    shasums_path = cache_dir / f"SHASUMS256-{version}.txt"
    if not shasums_path.is_file():
        url = f"{base_url.rstrip('/')}/{version}/SHASUMS256.txt"
        print(f"[node-runtime] Fetching official checksums: {url}")
        download_file(url, shasums_path)
    for line in shasums_path.read_text(encoding="utf-8").splitlines():
        parts = line.strip().split()
        if len(parts) == 2 and parts[1] == archive_name:
            return parts[0].lower()
    raise RuntimeError(f"Checksum for {archive_name} not found in {shasums_path}")


def verify_static_node_binary(node_bin: Path, expected_arch: str) -> list[str]:
    if not node_bin.is_file() or node_bin.is_symlink():
        raise RuntimeError(f"Expected regular executable at {node_bin}")
    if not os.access(node_bin, os.X_OK):
        raise RuntimeError(f"Node binary is not executable: {node_bin}")

    archs = subprocess.check_output(["/usr/bin/lipo", "-archs", str(node_bin)], text=True).split()
    if expected_arch not in archs:
        raise RuntimeError(f"Node binary arch mismatch: expected {expected_arch}, got {archs}")

    otool_out = subprocess.check_output(["/usr/bin/otool", "-L", str(node_bin)], text=True)
    linked: list[str] = []
    for raw_line in otool_out.splitlines()[1:]:
        line = raw_line.strip()
        if not line:
            continue
        lib = line.split(" (", 1)[0].strip()
        linked.append(lib)
        for bad in FORBIDDEN_DYLIB_FRAGMENTS:
            if bad in lib:
                raise RuntimeError(
                    f"BLOCKED: Node binary links forbidden external dylib ({bad}): {lib}"
                )
        if not lib.startswith(ALLOWED_DYLIB_PREFIXES):
            raise RuntimeError(f"BLOCKED: Unexpected non-system dylib dependency in Node: {lib}")

    return linked


def write_wrapper_script(path: Path, js_rel_path: str) -> None:
    content = (
        "#!/bin/sh\n"
        'SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"\n'
        f'exec "$SCRIPT_DIR/node" "$SCRIPT_DIR/../{js_rel_path}" "$@"\n'
    )
    path.write_text(content, encoding="utf-8")
    path.chmod(0o755)


def prepare_node_runtime(
    output_dir: Path,
    version: str = DEFAULT_NODE_VERSION,
    arch: str | None = None,
    dist_base: str = DEFAULT_DIST_BASE,
    cache_dir: Path = DEFAULT_CACHE_DIR,
) -> dict:
    if not version.startswith("v24."):
        raise ValueError(f"Luna Agent Phase 1 requires Node v24.x LTS, got: {version}")

    target_arch = arch or ("arm64" if platform.machine() == "arm64" else "x64")
    if target_arch not in ("arm64", "x64"):
        raise ValueError(f"Unsupported macOS architecture: {target_arch}")

    archive_stem = f"node-{version}-darwin-{target_arch}"
    archive_name = f"{archive_stem}.tar.gz"
    cache_dir.mkdir(parents=True, exist_ok=True)
    archive_path = cache_dir / archive_name

    expected_sha = fetch_expected_sha256(dist_base, version, archive_name, cache_dir)
    if archive_path.is_file():
        actual_sha = sha256_file(archive_path)
        if actual_sha != expected_sha:
            print(f"[node-runtime] Cached archive checksum mismatch, re-downloading {archive_name}...")
            archive_path.unlink()

    if not archive_path.is_file():
        url = f"{dist_base.rstrip('/')}/{version}/{archive_name}"
        print(f"[node-runtime] Downloading official Node {version} ({target_arch}): {url}")
        download_file(url, archive_path)
        actual_sha = sha256_file(archive_path)
        if actual_sha != expected_sha:
            archive_path.unlink(missing_ok=True)
            raise RuntimeError(
                f"SHA-256 verification failed for {archive_name}: expected {expected_sha}, got {actual_sha}"
            )
    else:
        print(f"[node-runtime] Using verified cached archive: {archive_path}")

    with tempfile.TemporaryDirectory(prefix="luna-node-stage-") as tmp_dir:
        tmp_root = Path(tmp_dir)
        with tarfile.open(archive_path, "r:gz") as tf:
            members = tf.getmembers()
            for m in members:
                if os.path.isabs(m.name) or ".." in Path(m.name).parts:
                    raise RuntimeError(f"Unsafe tar entry: {m.name}")
            tf.extractall(tmp_root)

        extracted = tmp_root / archive_stem
        src_node = extracted / "bin/node"
        src_npm_dir = extracted / "lib/node_modules/npm"
        src_license = extracted / "LICENSE"

        if not src_node.is_file():
            raise RuntimeError(f"Missing bin/node in {archive_name}")
        if not src_npm_dir.is_dir():
            raise RuntimeError(f"Missing lib/node_modules/npm in {archive_name}")

        linked_dylibs = verify_static_node_binary(src_node, target_arch)

        staged = tmp_root / "staged"
        (staged / "bin").mkdir(parents=True, exist_ok=True)
        (staged / "lib/node_modules").mkdir(parents=True, exist_ok=True)

        shutil.copy2(src_node, staged / "bin/node")
        (staged / "bin/node").chmod(0o755)
        shutil.copytree(src_npm_dir, staged / "lib/node_modules/npm", symlinks=False)
        if src_license.is_file():
            shutil.copy2(src_license, staged / "NODE-LICENSE")

        # Portable wrapper scripts (no symlinks that could break codesign/notarization)
        write_wrapper_script(staged / "bin/npm", "lib/node_modules/npm/bin/npm-cli.js")
        write_wrapper_script(staged / "bin/npx", "lib/node_modules/npm/bin/npx-cli.js")

        # Remove any symlinks inside npm tree so bundle verification stays strict and portable
        for root, dirs, files in os.walk(staged / "lib/node_modules/npm", followlinks=False):
            for name in list(dirs) + list(files):
                p = Path(root) / name
                if stat.S_ISLNK(p.lstat().st_mode):
                    p.unlink()

        metadata = {
            "version": version,
            "arch": target_arch,
            "archiveName": archive_name,
            "archiveSha256": expected_sha,
            "nodeBinarySha256": sha256_file(staged / "bin/node"),
            "linkedSystemDylibs": linked_dylibs,
            "verifiedZeroExternalDylibs": True,
            "preparedAt": datetime.now(timezone.utc).isoformat(),
        }
        (staged / "runtime-node.json").write_text(
            json.dumps(metadata, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )

        if output_dir.exists():
            shutil.rmtree(output_dir)
        output_dir.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(str(staged), str(output_dir))

    print(
        f"[node-runtime] Ready: {output_dir} "
        f"(Node {version} {target_arch}, {len(linked_dylibs)} system dylibs, 0 external)"
    )
    return metadata


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path, help="Destination directory for staged Node runtime")
    parser.add_argument("--version", default=DEFAULT_NODE_VERSION, help="Official Node v24 LTS version (e.g. v24.23.0)")
    parser.add_argument("--arch", default=None, choices=("arm64", "x64"), help="Target macOS architecture")
    parser.add_argument("--dist-base", default=DEFAULT_DIST_BASE, help="Official dist base URL")
    parser.add_argument("--cache-dir", default=DEFAULT_CACHE_DIR, type=Path, help="Local download cache directory")
    args = parser.parse_args()
    prepare_node_runtime(
        output_dir=args.output,
        version=args.version,
        arch=args.arch,
        dist_base=args.dist_base,
        cache_dir=args.cache_dir,
    )


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        sys.exit(1)
