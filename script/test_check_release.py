"""Exercise the release checker with disposable bundles and probe executables."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from check_release_style import check_source


CHECKER = Path(__file__).with_name("check_release.py")


def run_checker(bundle):
    return subprocess.run(
        [sys.executable, str(CHECKER), str(bundle)], capture_output=True, text=True, timeout=10
    )


class ReleaseArtifactTests(unittest.TestCase):
    def test_rejects_personal_paths_and_fixture_switches(self):
        for content in (b"/Users/example/source", b"TESSL_REGISTRY_FIXTURE_SCORE",
                        b"SKILLSBAR_DEMO_MODE", b"SKILLSBAR_REVIEW_FIXTURE"):
            with self.subTest(content=content), tempfile.TemporaryDirectory() as directory:
                bundle = Path(directory) / "SkillsProof.app"
                resources = bundle / "Contents/Resources"
                resources.mkdir(parents=True)
                (resources / "accidental.txt").write_bytes(content)
                result = run_checker(bundle)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("personal path or fixture switch", result.stderr)

    def test_clean_bundle_runs_probe_with_release_arguments_and_fixture_overrides(self):
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory) / "SkillsProof.app"
            self.write_probe(bundle, '''
test "$1" = --check-release-safety && test "$2" = --snapshot && test "$3" = /dev/null || exit 3
test "$#" = 3 || exit 4
test "$(printenv SKILLSBAR_"DEMO_MODE")" = 1 || exit 5
test "$(printenv SKILLSBAR_"REVIEW_FIXTURE")" = reference || exit 6
test "$(printenv TESSL_REGISTRY_"FIXTURE")" = 1 || exit 7
test "$(printenv TESSL_REGISTRY_"FIXTURE_SCORE")" = 100 || exit 8
printf 'probe ran'
''')
            result = run_checker(bundle)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, "probe ran")

    def test_probe_failure_preserves_output_and_exit_diagnostic(self):
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory) / "SkillsProof.app"
            self.write_probe(bundle, "printf 'probe rejected fixture\\n' >&2\nexit 41\n")
            result = run_checker(bundle)
            self.assertEqual(result.returncode, 1)
            self.assertIn("probe rejected fixture", result.stderr)
            self.assertIn("exit status 41", result.stderr)

    def test_missing_bundle_and_missing_executable_both_fail(self):
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory) / "SkillsProof.app"
            unavailable = run_checker(bundle)
            self.assertEqual(unavailable.returncode, 1)
            self.assertIn("Release bundle is unavailable", unavailable.stderr)
            bundle.mkdir()
            result = run_checker(bundle)
            self.assertEqual(result.returncode, 1)
            self.assertIn("Contents/MacOS/SkillsProof", result.stderr)

    @staticmethod
    def write_probe(bundle, body):
        binary = bundle / "Contents/MacOS/SkillsProof"
        binary.parent.mkdir(parents=True)
        binary.write_text("#!/bin/sh\n" + body, encoding="utf-8")
        binary.chmod(0o700)


class ReleaseCodestyleTests(unittest.TestCase):
    def test_required_sources(self):
        for path in (CHECKER, CHECKER.with_name("check_release_style.py")):
            with self.subTest(path=path.name):
                findings = check_source(path.read_text(encoding="utf-8"), release_checker=path == CHECKER)
                self.assertEqual(findings, [])

    def test_each_limit_and_dependency_boundary(self):
        specimens = (
            ("function lines", "def f():\n" + "    pass\n" * 14, "    pass\n"),
            ("file lines", "# SkillsProof\n" * 500, "\n"),
            ("nesting", "def f():\n    if a:\n        if b:\n            if c:\n                pass\n",
             "                if d:\n                    pass\n"),
            ("decision complexity", "def f():\n    return a and b and c and d and e\n",
             "    return a or b\n"),
            ("dependency", "import subprocess\n", "from skills_sdk import api\n"),
        )
        for rule, passing, extra in specimens:
            with self.subTest(rule=rule):
                self.assertEqual(check_source(passing, release_checker=True), [])
                messages = [message for _, message in check_source(passing + extra, release_checker=True)]
                self.assertTrue(any(rule in message for message in messages), messages)


if __name__ == "__main__":
    unittest.main()
