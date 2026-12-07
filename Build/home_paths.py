"""Read-only check of the bytes actually being delivered, including native code and dSYMs."""
import mmap
import os
from pathlib import Path
import pwd
import re
import stat


def private_homes():
    return {str(Path(s).resolve()) for s in (Path.home(), pwd.getpwuid(os.getuid()).pw_dir)
            if str(s) not in ("", "/")}


def prepare_dsym(dsym):
    """Relocation records name the linked executable; keep only its portable name."""
    resources = dsym / "Contents/Resources"
    for record in (resources / "Relocations").glob("*/*.yml"):
        if record.is_symlink() or not record.resolve().is_relative_to(dsym.resolve()):
            raise ValueError("Unexpected relocation record link")
        original = record.read_text()
        # dsymutil emits a single-quoted absolute path; preserve all address records.
        match = re.search(r"(?m)^(binary-path:[ \t]+)'(/(?:[^'\n]|'')*)'$", original)
        if match:
            name = Path(match[2].replace("''", "'")).name
            if not (resources / "DWARF" / name).is_file():
                raise ValueError("dSYM has no matching DWARF executable")
            portable = match[1] + "'" + name.replace("'", "''") + "'"
            record.write_text(original[:match.start()] + portable + original[match.end():])
    scan_home_paths(dsym)


def scan_home_paths(product):
    product = Path(product)
    if product.is_symlink() or not product.is_dir():
        raise ValueError(f"Expected a product directory: {product.name}")
    prefixes = {value.encode(enc) for home in private_homes()
                for value in (home, home.replace("/", r"\/"))
                for enc in ("utf-8", "utf-16le", "utf-16be")}
    if not prefixes:
        raise ValueError("Cannot determine the builder home directory.")

    def fail(error):
        raise error

    for folder, dirs, files in os.walk(product, followlinks=False, onerror=fail):
        for name in dirs + files:
            path = Path(folder) / name
            mode = path.lstat().st_mode
            if stat.S_ISLNK(mode):
                target = os.readlink(path)
                if os.path.isabs(target) or not path.resolve(strict=True).is_relative_to(product.resolve()):
                    raise ValueError(f"External or absolute link: {path.relative_to(product)}")
                continue
            if stat.S_ISDIR(mode):
                continue
            if not stat.S_ISREG(mode):
                raise ValueError(f"Unexpected special file: {path.relative_to(product)}")
            with path.open("rb") as f:
                if os.fstat(f.fileno()).st_size:
                    with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as data:
                        if any(data.find(needle) >= 0 for needle in prefixes):
                            raise ValueError(f"Builder home path in {product.name}: {path.relative_to(product)}")


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("products", nargs="+", type=Path)
    for p in parser.parse_args().products:
        scan_home_paths(p)
        print("PASS:", p.name)
