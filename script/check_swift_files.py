"""Enforce the implementation file ceiling for the SkillsProof Swift targets."""
import argparse
import os
from pathlib import Path
import sys


FILE_LIMIT = 500
SOURCE_ROOT = Path(__file__).resolve().parents[1] / "Sources"


def raise_walk_error(error):
    raise error


def source_files(root):
    for directory, _, filenames in os.walk(root, onerror=raise_walk_error):
        for filename in filenames:
            if filename.endswith(".swift"):
                yield Path(directory) / filename


def check(root):
    files = sorted(source_files(root))
    if not files:
        raise ValueError(f"No Swift implementation files in {root}")
    exceeded = False
    for path in files:
        with path.open(encoding="utf-8", newline="") as source:
            count = sum(1 for _ in source)
        if count > FILE_LIMIT:
            print(f"{path.relative_to(root)}:{FILE_LIMIT + 1}: {count} physical lines, maximum is {FILE_LIMIT}",
                  file=sys.stderr)
            exceeded = True
    if not exceeded:
        print(f"Checked {len(files)} Swift files against the {FILE_LIMIT}-line ceiling.")
    return int(exceeded)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sources", type=Path, default=SOURCE_ROOT)
    root = parser.parse_args().sources
    try:
        return check(root)
    except (OSError, ValueError) as error:
        print(f"Swift file check blocked: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
