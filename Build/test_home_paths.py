import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import package_mac


class ReleasePaths(unittest.TestCase):
    def test_archive_relocation_keeps_addresses_and_drops_only_the_build_path(self):
        from home_paths import prepare_dsym
        with tempfile.TemporaryDirectory() as tmp:
            dsym = Path(tmp) / "Pi Link.app.dSYM"
            resources = dsym / "Contents/Resources"
            (resources / "DWARF").mkdir(parents=True)
            (resources / "DWARF/Pi Link").write_bytes(b"DWARF")
            record = resources / "Relocations/aarch64/Pi Link.yml"
            record.parent.mkdir(parents=True)
            body = "relocations:\n  - { offset: 0x123 }\n"
            record.write_text(f"binary-path:     '{Path.home()}/integration/build/Pi Link'\n" + body)
            prepare_dsym(dsym)
            self.assertEqual(record.read_text(), "binary-path:     'Pi Link'\n" + body)

    def test_dirty_artifact_cannot_be_delivered(self):
        home = os.fsencode(Path.home())
        cases = [
            ("Pi Link.app", "Contents/MacOS/Pi Link", b"\0" + home + b"\0"),
            ("Pi Link.app", "Contents/Resources/PiRuntime/bin/node", (os.fsdecode(home) + "/build").encode("utf-16le")),
            ("Phone.xcarchive", "dSYMs/Pi Link.app.dSYM/Contents/Resources/DWARF/Pi Link", home + b"/cache"),
        ]
        for name, entry, payload in cases:
            with self.subTest(entry=entry), tempfile.TemporaryDirectory() as tmp:
                staged = Path(tmp) / "stage" / name
                file = staged / entry
                file.parent.mkdir(parents=True)
                file.write_bytes(payload)
                output = Path(tmp) / "deliver"
                output.mkdir()
                with patch.object(package_mac, "DELIVERIES", output):
                    with self.assertRaises(ValueError):
                        package_mac.deliver(staged)
                    self.assertFalse(any(output.iterdir()))
                    self.assertTrue(staged.is_dir())
                    file.write_bytes(b"/PiLink/src/shared.swift")
                    self.assertEqual(package_mac.deliver(staged), output / name)


if __name__ == "__main__":
    unittest.main()
