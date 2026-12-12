#!/usr/bin/env python3
"""Luna Agent open-source privacy & forbidden-file guard.

Usage:
  python3 Scripts/check_privacy_guard.py --repo

Optional environment variable:
  EXTRA_PRIVACY_PATTERNS  Newline-separated regex patterns to block in addition
                          to the built-in generic rules (e.g. injected via CI secrets).
"""

import argparse
import os
import re
import sys

FORBIDDEN_FILENAMES = {
    "lifeos-workbench.json",
    "lifeos-records.json",
    "prototype-sample-state.json",
    "luna.env.json",
    "login.keychain-db",
    "sync-lifeos-workbench.py",
    ".env",
    ".env.local",
    ".env.production",
}

FORBIDDEN_EXTENSIONS = {
    ".p12",
    ".cer",
    ".mobileprovision",
    ".provisionprofile",
    ".pem",
    ".key",
    ".ipa",
    ".xcarchive",
}

SKIP_DIRS = {
    ".git",
    ".build",
    "node_modules",
    "DerivedData",
    "__pycache__",
    ".ruff_cache",
    ".stitch",
}

BINARY_EXTS = {
    ".png",
    ".jpg",
    ".jpeg",
    ".gif",
    ".webp",
    ".pdf",
    ".car",
    ".icns",
    ".ttf",
    ".otf",
    ".mp3",
    ".m4a",
    ".wav",
    ".zip",
    ".gz",
    ".tar",
}

# Generic patterns that should never appear in a public repository
GENERIC_PATTERNS = [
    (r"\b192\.168\.\d{1,3}\.\d{1,3}\b", "Private LAN IPv4 (192.168.x.x)"),
    (
        r"\b100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d{1,3}\.\d{1,3}\b",
        "CGNAT / Tailscale IP (100.64-127.x.x)",
    ),
    (
        r"/Users/(?!you\b|runner\b|example\b)[A-Za-z0-9._-]+(?:/|[\"'\s]|$)",
        "Hardcoded macOS local user path (/Users/<name>)",
    ),
    (r"DEVELOPMENT_TEAM\s*=\s*[A-Z0-9]{10}\b", "Hardcoded Apple Developer Team ID"),
    (
        r"(?<![A-Za-z0-9-])(?!example\.|private\.|relay\.)[A-Za-z0-9-]+\.llmrelay\.ai\b",
        "Private llmrelay.ai subdomain (*.llmrelay.ai)",
    ),
    (r"-----BEGIN (?:RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----", "Private key material"),
]

# Files where documentation/guard examples intentionally reference patterns
SELF_ALLOWLIST_PATHS = {
    "Scripts/check_privacy_guard.py",
    ".github/workflows/privacy-secret-guard.yml",
    ".gitleaks.toml",
}


def load_patterns() -> list[tuple[re.Pattern[str], str]]:
    compiled = [(re.compile(pat, re.IGNORECASE), desc) for pat, desc in GENERIC_PATTERNS]
    extra = os.environ.get("EXTRA_PRIVACY_PATTERNS", "").strip()
    if extra:
        for idx, raw in enumerate(extra.splitlines(), 1):
            pat = raw.strip()
            if not pat or pat.startswith("#"):
                continue
            compiled.append((re.compile(pat, re.IGNORECASE), f"Custom privacy rule #{idx}"))
    return compiled


def scan_file(
    full_path: str,
    rel_path: str,
    patterns: list[tuple[re.Pattern[str], str]],
) -> list[str]:
    hits: list[str] = []
    try:
        with open(full_path, encoding="utf-8", errors="ignore") as fh:
            for line_no, line in enumerate(fh, 1):
                for rx, desc in patterns:
                    if rx.search(line):
                        snippet = line.strip()[:120]
                        hits.append(f"[HIT] {rel_path}:{line_no} ({desc}): {snippet}")
                        break
    except OSError as exc:
        hits.append(f"[READ_ERROR] {rel_path}: {exc}")
    return hits


def scan_repo(root: str) -> list[str]:
    patterns = load_patterns()
    findings: list[str] = []

    for cur_root, dirs, files in os.walk(root):
        rel_dir = os.path.relpath(cur_root, root).replace(os.sep, "/")
        dirs[:] = [
            d for d in dirs if d not in SKIP_DIRS and not (rel_dir == "Build" and d == "out")
        ]
        for name in sorted(files):
            if name == ".git":
                continue
            full_path = os.path.join(cur_root, name)
            rel_path = os.path.relpath(full_path, root).replace(os.sep, "/")
            low_name = name.lower()
            _, ext = os.path.splitext(low_name)

            if low_name in FORBIDDEN_FILENAMES:
                findings.append(f"[FORBIDDEN_FILE] {rel_path}")
            elif ext in FORBIDDEN_EXTENSIONS:
                findings.append(f"[FORBIDDEN_EXT] {rel_path}")
            elif ext not in BINARY_EXTS and rel_path not in SELF_ALLOWLIST_PATHS:
                findings.extend(scan_file(full_path, rel_path, patterns))

    return findings


def main() -> int:
    parser = argparse.ArgumentParser(description="Luna Agent privacy & forbidden-file guard")
    parser.add_argument("--repo", action="store_true", help="Scan the repository working tree")
    parser.parse_args()

    root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
    findings = scan_repo(root)
    if findings:
        print(f"PRIVACY_GUARD_FAILED: found {len(findings)} issue(s):", file=sys.stderr)
        for item in findings[:80]:
            print("  " + item, file=sys.stderr)
        if len(findings) > 80:
            print(f"  ... {len(findings) - 80} more omitted", file=sys.stderr)
        return 1

    print("PRIVACY_GUARD_PASSED: 0 privacy/forbidden-file hits")
    return 0


if __name__ == "__main__":
    sys.exit(main())
