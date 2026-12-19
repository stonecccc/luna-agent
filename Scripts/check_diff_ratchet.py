#!/usr/bin/env python3
"""Incremental monolith file-length ratchet for Luna Agent.

Rules:
  - New source files: recommended <= 400 lines, hard limit 600 lines.
  - Existing files <= 600 lines: must not grow beyond 600 lines.
  - Legacy monolith files (> 600 lines in HEAD): shrink-only ratchet (no net line growth).

Usage:
  python3 Scripts/check_diff_ratchet.py --staged
  python3 Scripts/check_diff_ratchet.py --base main
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys

CODE_EXTS = {".swift", ".js", ".mjs", ".cjs", ".ts", ".tsx", ".jsx", ".py", ".sh"}
EXCLUDED_PREFIXES = ("Build/", "DerivedData/", ".build/", "node_modules/", "deploy/")
SOFT_LIMIT = 400
HARD_LIMIT = 600


def run_git(args: list[str], root: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *args],
        cwd=root,
        text=True,
        capture_output=True,
        check=False,
    )


def count_lines(text: str) -> int:
    return len(text.splitlines())


def is_checked_code_file(rel_path: str) -> bool:
    if any(rel_path.startswith(prefix) for prefix in EXCLUDED_PREFIXES):
        return False
    _, ext = os.path.splitext(rel_path.lower())
    return ext in CODE_EXTS


def get_changed_entries(root: str, staged: bool, base: str | None) -> list[tuple[str, str]]:
    if staged:
        cmd = ["diff", "--cached", "--name-status", "--diff-filter=ACMR"]
    elif base:
        cmd = ["diff", "--name-status", "--diff-filter=ACMR", f"{base}...HEAD"]
    else:
        cmd = ["diff", "--name-status", "--diff-filter=ACMR", "HEAD"]

    res = run_git(cmd, root)
    if res.returncode != 0:
        raise RuntimeError(f"git {' '.join(cmd)} failed: {res.stderr.strip()}")

    entries: list[tuple[str, str]] = []
    for raw in res.stdout.splitlines():
        parts = raw.split("\t")
        if len(parts) < 2:
            continue
        status = parts[0]
        rel_path = parts[-1]
        if is_checked_code_file(rel_path):
            entries.append((status, rel_path))
    return entries


def read_new_line_count(root: str, rel_path: str, staged: bool) -> int:
    if staged:
        res = run_git(["show", f":{rel_path}"], root)
        if res.returncode == 0:
            return count_lines(res.stdout)
    full_path = os.path.join(root, rel_path)
    with open(full_path, encoding="utf-8", errors="ignore") as fh:
        return sum(1 for _ in fh)


def read_old_line_count(root: str, rel_path: str, ref: str) -> int | None:
    res = run_git(["show", f"{ref}:{rel_path}"], root)
    if res.returncode != 0:
        return None
    return count_lines(res.stdout)


def evaluate_entry(
    root: str,
    status: str,
    rel_path: str,
    staged: bool,
    old_ref: str,
    max_legacy_growth: int,
) -> tuple[str | None, str | None]:
    new_lines = read_new_line_count(root, rel_path, staged)
    old_lines = None if status.startswith("A") else read_old_line_count(root, rel_path, old_ref)

    if old_lines is None:
        if new_lines > HARD_LIMIT:
            return (
                f"[NEW_FILE_TOO_LONG] {rel_path}: {new_lines} lines (hard limit {HARD_LIMIT}). "
                "Split into smaller modules before committing.",
                None,
            )
        if new_lines > SOFT_LIMIT:
            return (
                None,
                f"[WARN] {rel_path}: new file has {new_lines} lines (recommended <= {SOFT_LIMIT}).",
            )
        return None, None

    if old_lines <= HARD_LIMIT and new_lines > HARD_LIMIT:
        return (
            f"[GREW_PAST_LIMIT] {rel_path}: {old_lines} -> {new_lines} lines "
            f"(crossed hard limit {HARD_LIMIT}). Extract new logic into a separate file.",
            None,
        )

    if old_lines > HARD_LIMIT:
        delta = new_lines - old_lines
        if delta > max_legacy_growth:
            return (
                f"[MONOLITH_RATCHET] {rel_path}: legacy monolith grew {old_lines} -> {new_lines} "
                f"(+{delta}, allowed +{max_legacy_growth}). "
                "Extract new code into an extension or helper file instead.",
                None,
            )
        if delta < 0:
            return (
                None,
                f"[SHRUNK] {rel_path}: legacy monolith reduced {old_lines} -> {new_lines} ({delta}).",
            )

    return None, None


def main() -> int:
    parser = argparse.ArgumentParser(description="Incremental monolith file-length ratchet")
    parser.add_argument("--staged", action="store_true", help="Inspect staged changes")
    parser.add_argument("--base", default=None, help="Compare against a base git ref")
    parser.add_argument(
        "--max-legacy-growth",
        type=int,
        default=0,
        help="Max net added lines allowed for legacy >600-line files (default: 0, shrink-only)",
    )
    args = parser.parse_args()

    root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
    old_ref = args.base or "HEAD"
    entries = get_changed_entries(root, staged=args.staged, base=args.base)

    if not entries:
        print("RATCHET_PASSED: 0 changed code files to inspect")
        return 0

    errors: list[str] = []
    notes: list[str] = []
    for status, rel_path in entries:
        err, note = evaluate_entry(
            root=root,
            status=status,
            rel_path=rel_path,
            staged=args.staged,
            old_ref=old_ref,
            max_legacy_growth=args.max_legacy_growth,
        )
        if err:
            errors.append(err)
        if note:
            notes.append(note)

    for note in notes:
        print(note)

    if errors:
        print(f"RATCHET_FAILED: {len(errors)} violation(s):", file=sys.stderr)
        for err in errors:
            print("  " + err, file=sys.stderr)
        return 1

    print(f"RATCHET_PASSED: {len(entries)} changed code file(s) within limits")
    return 0


if __name__ == "__main__":
    sys.exit(main())
