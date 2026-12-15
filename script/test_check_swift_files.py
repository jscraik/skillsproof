"""Exercise the Swift file gate at its ceiling and on failed discovery."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


CHECKER = Path(__file__).with_name("check_swift_files.py")


def run_gate(root):
    return subprocess.run(
        [sys.executable, str(CHECKER), "--sources", str(root)],
        capture_output=True, text=True, timeout=10
    )


class SwiftFileGateTests(unittest.TestCase):
    def test_accepts_ceiling_and_rejects_one_more_line_without_final_newline(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "DashboardModels.swift"
            source.write_text("// Dashboard model\n" * 500, encoding="utf-8")
            self.assertEqual(run_gate(root).returncode, 0)
            with source.open("a", encoding="utf-8") as output:
                output.write("// Additional line")
            result = run_gate(root)
            self.assertEqual(result.returncode, 1)
            self.assertIn("DashboardModels.swift:501: 501 physical lines", result.stderr)

    def test_missing_source_directory_blocks(self):
        with tempfile.TemporaryDirectory() as directory:
            result = run_gate(Path(directory) / "Sources")
            self.assertEqual(result.returncode, 2)
            self.assertIn("Swift file check blocked:", result.stderr)


if __name__ == "__main__":
    unittest.main()
