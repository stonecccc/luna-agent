"""Refresh explicit Swift references in project.pbxproj for PiLinkPhone, PiLinkMac, PiLinkWatch, and PiLinkLiveActivity."""

import hashlib
import re
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def _iter_swift_files(folder: Path, recursive: bool):
    if not folder.exists():
        return []
    pattern = "**/*.swift" if recursive else "*.swift"
    results = []
    for p in sorted(folder.glob(pattern)):
        if any(part.startswith(".") for part in p.relative_to(folder).parts):
            continue
        if p.is_symlink() or not p.is_file():
            continue
        if re.search(
            r"(Tests?|Checks?|Harness|Fixture)(?:Main)?$|^(test_|Test[A-Z])|\.test$", p.stem
        ):
            continue
        if re.search(r"^\s*(?:@testable\s+)?import\s+(?:XCTest|Testing)\b", p.read_text(), re.M):
            continue
        if not re.fullmatch(r"[\w+-]+\.swift", p.name):
            raise ValueError("Unexpected Swift filename: " + p.name)
        results.append(p)
    return results


def refresh():
    project = ROOT / "PiLink.xcodeproj/project.pbxproj"
    previous = project.read_text()
    blocks = {
        k: []
        for k in (
            "refs",
            "buildrefs",
            "Shared",
            "Phone",
            "Sources",
            "Watch",
            "WatchWidgetShared",
            "WatchWidget",
            "LiveActivityShared",
            "LiveActivity",
            "PhoneSources",
            "MacSources",
            "WatchSources",
            "WatchWidgetSources",
            "LiveActivitySources",
        )
    }
    configs = (
        ("Shared", False, ("PhoneSources", "MacSources")),
        ("Phone", False, ("PhoneSources",)),
        ("Sources", True, ("PhoneSources", "MacSources")),
        ("Watch", False, ("WatchSources",)),
        ("WatchWidgetShared", False, ("WatchSources", "WatchWidgetSources")),
        ("WatchWidget", False, ("WatchWidgetSources",)),
        ("LiveActivityShared", False, ("PhoneSources", "MacSources", "LiveActivitySources")),
        ("LiveActivity", False, ("LiveActivitySources",)),
    )
    for folder, recursive, targets in configs:
        base = ROOT / folder
        for p in _iter_swift_files(base, recursive):
            rel = p.relative_to(base).as_posix()

            def uid(slot, folder=folder, rel=rel):
                return hashlib.sha256(f"{folder}/{rel}:{slot}".encode()).hexdigest()[:24].upper()

            ref = f"{uid('file')} /* {rel} */"
            blocks["refs"].append(
                f'\t\t{ref} = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "{rel}"; sourceTree = "<group>"; }};'
            )
            blocks[folder].append(f"\t\t\t\t{ref},")
            for t in targets:
                build = f"{uid(t)} /* {rel} in Sources */"
                blocks["buildrefs"].append(
                    f"\t\t{build} = {{isa = PBXBuildFile; fileRef = {ref}; }};"
                )
                blocks[t].append(f"\t\t\t\t{build},")

    contents = previous
    for k, lines in blocks.items():
        start, end = (f"/* PiLink:{k} {side} */" for side in ("begin", "end"))
        if start not in contents:
            continue
        head, body = contents.split(start)
        _, tail = body.split(end)
        contents = head + "\n".join([start, *lines, end]) + tail
    if contents != previous:
        with tempfile.NamedTemporaryFile(mode="w", dir=project.parent, delete=False) as f:
            f.write(contents)
        new = Path(f.name)
        new.chmod(0o644)
        new.replace(project)


if __name__ == "__main__":
    refresh()
