#!/usr/bin/env python3
"""Check a packaged release, including hostile fixture environment overrides."""
import argparse
import os
from pathlib import Path
import stat
import subprocess
import sys


FORBIDDEN = (b"/Users/", b"SKILLSBAR_DEMO_MODE", b"SKILLSBAR_REVIEW_FIXTURE", b"TESSL_REGISTRY_FIXTURE")


def raise_walk_error(error):
    raise error


def inspect_contents(bundle):
    if not bundle.is_dir():
        raise ValueError(f"Release bundle is unavailable: {bundle}")
    for directory, _, filenames in os.walk(bundle, onerror=raise_walk_error):
        for filename in filenames:
            inspect_file(Path(directory) / filename, bundle)


def inspect_file(path, bundle):
    if not stat.S_ISREG(path.stat().st_mode):
        return
    data = path.read_bytes()
    if any(marker in data for marker in FORBIDDEN):
        raise ValueError(f"Release contains a personal path or fixture switch: {path.relative_to(bundle)}")


def probe_executable(bundle):
    binary = bundle / "Contents/MacOS/SkillsProof"
    environment = dict(os.environ)
    environment.update(SKILLSBAR_DEMO_MODE="1", SKILLSBAR_REVIEW_FIXTURE="reference",
                       TESSL_REGISTRY_FIXTURE="1", TESSL_REGISTRY_FIXTURE_SCORE="100")
    subprocess.run([str(binary), "--check-release-safety", "--snapshot", "/dev/null"],
                   env=environment, check=True, timeout=30)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    bundle = parser.parse_args().bundle
    try:
        bundle = bundle.resolve()
        inspect_contents(bundle)
        probe_executable(bundle)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"Release check failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
