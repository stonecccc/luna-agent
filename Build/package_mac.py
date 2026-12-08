"""Seal a local or distributable copy of Luna Agent for macOS with a blocking personal-data audit gate."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import mmap
import os
import platform
import plistlib
import pwd
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

from home_paths import scan_home_paths

ROOT = Path(__file__).resolve().parent.parent
OUT = Path.home() / "Library/Caches/PiLinkBuild" / hashlib.sha256(os.fsencode(ROOT)).hexdigest()[:12]
DELIVERIES = Path(os.environ.get("PI_LINK_OUTPUT_DIR", str(ROOT / "Build/out")))
APP = OUT / "mac/Build/Products/Release/Luna Agent.app"
# Output contract of Runtime/prepare.py, not the source checkout or a runtime state directory.
TOP = {"start", "bin", "app", "boot.cjs", "rotate-preview-secrets.cjs",
       "runtime.json", "NODE-LICENSE", "PI-WEB-LICENSE"}
PRIVATE = {".git", ".ssh", ".aws", ".config", ".pi", ".pi-web", ".codex", ".claude",
           ".npmrc", ".netrc", ".git-credentials", ".ds_store", ".gnupg", "auth.json",
           "credentials.json", "sessions.jsonl", "settings.json", "models.json", "id_rsa", "id_ed25519",
           "login.keychain-db", "luna.env.json", "lifeos-workbench.json", "lifeos-records.json",
           "prototype-sample-state.json"}
MACH = {bytes.fromhex(v) for v in ("feedface", "feedfacf", "cefaedfe", "cffaedfe",
                                     "cafebabe", "bebafeca", "cafebabf", "bfbafeca")}
PEM = re.compile(rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----\s+[A-Za-z0-9+/=]{32}")
LOCAL_HOME = os.fsencode(Path.home()) + b"/"


def _builder_homes():
    homes = {
        str(Path(s).resolve())
        for s in (Path.home(), pwd.getpwuid(os.getuid()).pw_dir)
        if str(s) not in ("", "/")
    }
    homes.add("/Users/you")
    return sorted(homes)


def _build_privacy_patterns():
    patterns = [
        ("owner-name-cn", re.compile("Owner".encode("utf-8"))),
        ("owner-handle-owner", re.compile(rb"owner", re.IGNORECASE)),
        ("owner-handle-demo", re.compile(rb"example-user", re.IGNORECASE)),
        ("owner-handle-demo2", re.compile(rb"example-handle", re.IGNORECASE)),
        ("owner-email", re.compile(rb"you@example\.com", re.IGNORECASE)),
        ("private-domain-example", re.compile(rb"private\.example\.internal", re.IGNORECASE)),
        ("lan-ip-192-168", re.compile(rb"192\.168\.")),
        ("owner-workspace-id", re.compile(rb"00000000", re.IGNORECASE)),
        ("secret-private-key", re.compile(rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----")),
        ("secret-sk-token", re.compile(rb"(?<![A-Za-z0-9_])sk-[A-Za-z0-9_-]{16,}")),
        ("secret-ghp-token", re.compile(rb"(?<![A-Za-z0-9_])ghp_[A-Za-z0-9]{20,}")),
        ("secret-glpat-token", re.compile(rb"(?<![A-Za-z0-9_])glpat-[A-Za-z0-9_-]{16,}")),
        ("secret-bearer-token", re.compile(rb"Bearer\s+[A-Za-z0-9._-]{24,}")),
    ]
    literal_needles = []
    for home in _builder_homes():
        for variant in (home, home.replace("/", r"\/")):
            for enc in ("utf-8", "utf-16le", "utf-16be"):
                literal_needles.append((f"local-home-{enc}", variant.encode(enc)))
    for text, label in (("example.com", "private-domain-utf16"), ("192.168.", "lan-ip-utf16"), ("00000000", "workspace-utf16")):
        for enc in ("utf-16le", "utf-16be"):
            literal_needles.append((f"{label}-{enc}", text.encode(enc)))
    return patterns, literal_needles


def scan_personal_data(bundle_path, report_path=None):
    """Blocking privacy/secret gate over every file (text, plist, JSON, Mach-O binary, PiRuntime) in bundle_path."""
    root = Path(bundle_path).resolve(strict=True)
    if root.is_symlink() or not root.is_dir():
        raise ValueError(f"Expected an app bundle directory for privacy scan: {bundle_path}")
    patterns, literal_needles = _build_privacy_patterns()
    findings = []
    scanned_files = 0
    scanned_bytes = 0

    for folder, dirs, files in os.walk(root, followlinks=False):
        for name in dirs + files:
            p = Path(folder) / name
            rel = str(p.relative_to(root))
            low = name.lower()
            if (low in PRIVATE or low.startswith(".env") or
                    low.endswith((".keychain-db", ".provisionprofile", ".mobileprovision", ".p12", ".pfx", ".p8"))):
                findings.append({"file": rel, "rule": "forbidden-private-filename", "detail": name})
                continue
            mode = p.lstat().st_mode
            if stat.S_ISLNK(mode):
                target = os.readlink(p)
                if os.path.isabs(target) or not p.resolve(strict=True).is_relative_to(root):
                    findings.append({"file": rel, "rule": "nonportable-symlink", "detail": target})
                continue
            if stat.S_ISDIR(mode):
                continue
            if not stat.S_ISREG(mode):
                findings.append({"file": rel, "rule": "unexpected-special-file", "detail": oct(mode)})
                continue
            size = p.stat().st_size
            scanned_files += 1
            scanned_bytes += size
            if size == 0:
                continue
            with p.open("rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as data:
                for rule_name, needle in literal_needles:
                    pos = data.find(needle)
                    if pos >= 0:
                        findings.append({"file": rel, "rule": rule_name, "offset": pos})
                for rule_name, rx in patterns:
                    m = rx.search(data)
                    if m:
                        snippet = m.group(0)[:24].decode("utf-8", errors="replace")
                        findings.append({"file": rel, "rule": rule_name, "offset": m.start(), "matchPrefix": snippet})

    report = {
        "target": str(root),
        "scannedAt": datetime.now(timezone.utc).isoformat(),
        "scannedFiles": scanned_files,
        "scannedBytes": scanned_bytes,
        "ruleCount": len(patterns) + len(literal_needles) + 1,
        "hitCount": len(findings),
        "passed": len(findings) == 0,
        "findings": findings,
    }
    if report_path:
        rp = Path(report_path)
        rp.parent.mkdir(parents=True, exist_ok=True)
        rp.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    if findings:
        preview = "; ".join(f"{f['file']} [{f['rule']}]" for f in findings[:10])
        raise ValueError(f"Personal-data gate BLOCKED packaging ({len(findings)} hit(s)): {preview}")
    return report


def layout(root):
    if not root.is_dir() or {p.name for p in root.iterdir()} != TOP:
        raise ValueError("Expected the prepared PiRuntime layout; extra or missing top-level entries.")
    for name in ("start", "bin/node", "app/server.js", "app/package.json", "boot.cjs",
                 "rotate-preview-secrets.cjs", "runtime.json"):
        p = root / name
        if p.is_symlink() or not p.is_file():
            raise ValueError("Missing regular runtime file: " + name)
    if not all(os.access(root / n, os.X_OK) for n in ("start", "bin/node")):
        raise ValueError("PiRuntime/start and bin/node must be executable.")


def inspect_tree(root, scan):
    layout(root)
    machos = []
    for p in root.rglob("*"):
        name = p.name.lower()
        rel = p.relative_to(root)
        if (name in PRIVATE or name.startswith(".env") or
                name.endswith((".keychain-db", ".provisionprofile", ".mobileprovision", ".p12", ".pfx"))):
            raise ValueError(f"Private configuration filename in PiRuntime: {rel}")
        mode = p.lstat().st_mode
        if stat.S_ISLNK(mode):
            if os.path.isabs(os.readlink(p)) or not p.resolve(strict=True).is_relative_to(root):
                raise ValueError(f"Nonportable symlink in PiRuntime: {rel}")
        elif stat.S_ISREG(mode):
            if scan and p.stat().st_size:
                with p.open("rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as data:
                    if data.find(LOCAL_HOME) >= 0 or PEM.search(data):
                        raise ValueError(f"Local home path or private key material in PiRuntime: {rel}")
                    if data[:4] in MACH and p.suffix != ".class":
                        machos.append(p)
        elif not stat.S_ISDIR(mode):
            raise ValueError(f"Special file in PiRuntime: {rel}")
    return machos


def copy_file(src, dst):
    shutil.copyfile(src, dst)
    shutil.copymode(src, dst)
    return dst


def sign_local(runtime, app):
    images = inspect_tree(runtime, scan=True)
    if runtime / "bin/node" not in images:
        raise ValueError("PiRuntime/bin/node is not a Mach-O executable.")
    archs = subprocess.check_output(["/usr/bin/lipo", "-archs", runtime / "bin/node"], text=True).split()
    if platform.machine() not in archs:
        raise ValueError("Node has no native slice for this acceptance Mac.")
    verify = ["/usr/bin/codesign", "--verify", "--strict", "--all-architectures"]
    for image in images:
        if subprocess.run(verify + [image], capture_output=True).returncode:
            if subprocess.run(["/usr/bin/codesign", "-d", image], capture_output=True).returncode == 0:
                raise ValueError(f"Damaged existing signature: {image.relative_to(runtime)}")
            subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", image], check=True)
            subprocess.run(verify + [image], check=True)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none",
                    "--options", "runtime", "--entitlements", ROOT / "Info/Mac.entitlements", app], check=True)
    subprocess.run(verify + ["--deep", app], check=True)
    return archs


def sign_standalone(app):
    verify = ["/usr/bin/codesign", "--verify", "--strict", "--all-architectures"]
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none",
                    "--options", "runtime", "--entitlements", ROOT / "Info/Mac.entitlements", app], check=True)
    subprocess.run(verify + ["--deep", app], check=True)


def deliver(staged, output_dir=None, report_path=None):
    scan_home_paths(staged)
    scan_personal_data(staged, report_path=report_path)
    out_dir = Path(output_dir) if output_dir else DELIVERIES
    out_dir.mkdir(parents=True, exist_ok=True)
    # Keep an existing acceptance result intact on a second build.
    target = out_dir / staged.name
    if target.exists() or target.is_symlink():
        stamp = datetime.now().strftime("%Y%m%d-%H%M%S-%f")
        target = out_dir / f"{staged.stem} {stamp}{staged.suffix}"
    staged.rename(target)
    return target


def _sha256_file(path):
    h = hashlib.sha256()
    with Path(path).open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def create_archives(app_path, output_dir, archive_mode, version_tag="1.0"):
    app_path = Path(app_path)
    out_dir = Path(output_dir)
    artifacts = {}
    if archive_mode in ("zip", "both"):
        zip_path = out_dir / f"Luna-Agent-macOS-{version_tag}.zip"
        if zip_path.exists():
            zip_path.unlink()
        subprocess.run(["/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(app_path), str(zip_path)], check=True)
        artifacts["zip"] = {"path": str(zip_path), "size": zip_path.stat().st_size, "sha256": _sha256_file(zip_path)}
    if archive_mode in ("dmg", "both"):
        dmg_path = out_dir / f"Luna-Agent-macOS-{version_tag}.dmg"
        if dmg_path.exists():
            dmg_path.unlink()
        with tempfile.TemporaryDirectory(prefix=".LunaDMG-", dir=out_dir) as dmg_stage:
            stage = Path(dmg_stage)
            shutil.copytree(app_path, stage / app_path.name, symlinks=True, copy_function=copy_file)
            os.symlink("/Applications", stage / "Applications")
            subprocess.run([
                "/usr/bin/hdiutil", "create", "-volname", "Luna Agent",
                "-srcfolder", str(stage), "-ov", "-format", "UDZO", str(dmg_path)
            ], check=True)
        artifacts["dmg"] = {"path": str(dmg_path), "size": dmg_path.stat().st_size, "sha256": _sha256_file(dmg_path)}
    return artifacts


def package(app_source=None, runtime_dir=None, output_dir=None, standalone=False, archive_mode="none", report_path=None):
    src_app = Path(app_source).resolve(strict=True) if app_source else APP
    plist_data = plistlib.loads((src_app / "Contents/Info.plist").read_bytes())
    if plist_data["CFBundleIdentifier"] != "app.lunaagent.client.mac":
        raise ValueError("Unexpected Mac product.")
    version_tag = f"{plist_data.get('CFBundleShortVersionString', '1.0')}-{plist_data.get('CFBundleVersion', '1')}"
    # An incremental build may have stale resources. Start from a known clean shell.
    resources = src_app / "Contents/Resources"
    allowed_resources = {
        "AppIcon.icns",
        "MacAppIcon.icns",
        "Assets.car",
        "Metadata.appintents",
        "luna-xyflow-canvas.html",
    }
    actual_resources = {p.name for p in resources.iterdir()} if resources.is_dir() else set()
    unexpected = actual_resources - allowed_resources
    if unexpected:
        raise ValueError(f"Unexpected Mac app resources ({', '.join(sorted(unexpected))}): clean and rebuild before packaging.")

    raw_runtime = runtime_dir if runtime_dir is not None else os.environ.get("PI_LINK_RUNTIME_DIR")
    if not raw_runtime and not standalone:
        raise ValueError("Set PI_LINK_RUNTIME_DIR to the prepared PiRuntime directory, or pass --standalone.")

    source = Path(raw_runtime).resolve(strict=True) if raw_runtime else None
    if source is not None:
        inspect_tree(source, scan=False)

    parent = Path(output_dir).resolve() if output_dir else DELIVERIES
    parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".PiLink-stage-", dir=parent) as staging:
        dest = Path(staging)
        app = dest / src_app.name
        shutil.copytree(src_app, app, symlinks=True, copy_function=copy_file)
        if source is not None:
            runtime = app / "Contents/Resources/PiRuntime"
            shutil.copytree(source, runtime, symlinks=True, copy_function=copy_file)
            archs = sign_local(runtime, app)
            mode_summary = f"Node: {', '.join(archs)}"
        else:
            sign_standalone(app)
            mode_summary = "standalone macOS app (no bundled PiRuntime)"
        app = deliver(app, output_dir=parent, report_path=report_path)
        report = scan_personal_data(app, report_path=report_path)
        artifacts = create_archives(app, parent, archive_mode, version_tag=version_tag) if archive_mode != "none" else {}
        print(f"Local ad-hoc signature verified ({mode_summary}); Privacy gate PASS ({report['scannedFiles']} files, 0 hits)\n{app}")
        for kind, info in artifacts.items():
            print(f"{kind.upper()}: {info['path']} ({info['size']} bytes, sha256={info['sha256']})")
        return {"app": str(app), "report": report, "artifacts": artifacts}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", help="Path to compiled Luna Agent.app")
    parser.add_argument("--runtime", help="Optional path to prepared PiRuntime directory")
    parser.add_argument("--standalone", action="store_true", help="Package standalone Luna Agent.app without PiRuntime")
    parser.add_argument("--output-dir", help="Output directory for packaged app and archives")
    parser.add_argument("--archive", choices=("none", "zip", "dmg", "both"), default="none", help="Also build distributable .zip/.dmg")
    parser.add_argument("--audit", help="Run blocking personal-data audit gate on an existing .app bundle and exit")
    parser.add_argument("--report", help="Write JSON audit report to this path")
    args = parser.parse_args()
    if args.audit:
        report = scan_personal_data(args.audit, report_path=args.report)
        print(json.dumps(report, ensure_ascii=False, indent=2))
        return
    package(
        app_source=args.app,
        runtime_dir=args.runtime,
        output_dir=args.output_dir,
        standalone=args.standalone,
        archive_mode=args.archive,
        report_path=args.report,
    )


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as e:
        sys.exit(str(e))
