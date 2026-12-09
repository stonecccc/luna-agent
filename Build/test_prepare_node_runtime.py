import unittest
from pathlib import Path
from unittest import mock

import prepare_node_runtime as pnr


class TestPrepareNodeRuntime(unittest.TestCase):
    def test_rejects_non_v24_version(self):
        with self.assertRaises(ValueError):
            pnr.prepare_node_runtime(Path("/tmp/unused"), version="v22.12.0")

    def test_blocks_homebrew_dylib_dependency(self):
        fake_node = Path("/bin/sh")
        fake_otool = (
            "/bin/sh:\n"
            "\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0)\n"
            "\t/opt/homebrew/opt/openssl@3/lib/libssl.3.dylib (compatibility version 3.0.0)\n"
        )
        with mock.patch("subprocess.check_output", side_effect=["arm64\n", fake_otool]):
            with self.assertRaises(RuntimeError) as ctx:
                pnr.verify_static_node_binary(fake_node, "arm64")
        self.assertIn("/opt/homebrew", str(ctx.exception))

    def test_accepts_system_only_dylibs(self):
        fake_node = Path("/bin/sh")
        fake_otool = (
            "/bin/sh:\n"
            "\t/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation (compatibility version 150.0.0)\n"
            "\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0)\n"
            "\t/usr/lib/libc++.1.dylib (compatibility version 1.0.0)\n"
        )
        with mock.patch("subprocess.check_output", side_effect=["arm64\n", fake_otool]):
            linked = pnr.verify_static_node_binary(fake_node, "arm64")
        self.assertEqual(len(linked), 3)


if __name__ == "__main__":
    unittest.main()
