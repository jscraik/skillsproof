"""Build the native XCTest bundle and verify simulated dashboard decisions on macOS."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
TEST = "SkillsBarTests.PipelineEvidenceLoaderTests/testExportNativeEvidence"
EXPECTED = {
    "missing-digest": (["Blocked"] + ["Unproven"] * 8, 0),
    "complete": (["Passed"] * 9, 100),
    "conflicting-runtime": (["Passed"] * 8 + ["Stale"], 95),
}


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixture", choices=EXPECTED, required=True)
    parser.add_argument("--gate", type=int, choices=range(1, 10), required=True)
    parser.add_argument("--appearance", choices=["light", "dark"], default="dark")
    parser.add_argument("--output", type=Path, required=True, help="New evidence directory")
    parser.add_argument("--build-path", type=Path, default=ROOT / ".build")
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Choose a new output directory to avoid mixing runs")
    return args


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def source_identity():
    files = [ROOT / "Package.swift", Path(__file__).resolve()]
    for directory in ("Sources", "Tests"):
        files.extend(p for p in (ROOT / directory).rglob("*")
                     if p.is_file() and not p.name.startswith(".") and "__pycache__" not in p.parts)
    inputs = {str(p.relative_to(ROOT)): sha(p) for p in files}
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    return {"baseRevision": revision, "inputsSHA256": hashlib.sha256(json.dumps(inputs, sort_keys=True).encode()).hexdigest()}


def build(path):
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(path / "verification-clang"))
    subprocess.run(["swift", "build", "--build-tests", "--build-system", "native", "--disable-sandbox", "--build-path", str(path)],
                   env=env, cwd=ROOT, check=True, timeout=600)
    return path / "debug" / "SkillsBarPackageTests.xctest"


def render(bundle, args, folder):
    env = dict(os.environ, SKILLSBAR_REVIEW_FIXTURE="live", SKILLSPROOF_EXPORT_DIRECTORY=str(folder),
               SKILLSPROOF_EXPORT_FIXTURE=args.fixture, SKILLSPROOF_EXPORT_GATE=str(args.gate),
               SKILLSPROOF_EXPORT_APPEARANCE=args.appearance)
    env.pop("SKILLSBAR_LIVE_INTEGRATION", None)
    subprocess.run(["xcrun", "xctest", "-XCTest", TEST, str(bundle)], cwd=ROOT,
                   env=env, check=True, timeout=180)


def verify_decisions(args, data):
    statuses, score = EXPECTED[args.fixture]
    actual = [(row["gate"], row["status"]) for row in data["gates"]]
    if actual != list(enumerate(statuses, 1)) or data["posture"] != score:
        raise ValueError(f"Unexpected {args.fixture} decisions: {actual}, score {data['posture']}")
    if sum(row["contribution"] for row in data["gates"]) != score:
        raise ValueError("Gate contributions do not match expected posture")
    digest = None if args.fixture == "missing-digest" else "sha256:" + "a" * 64
    if data["packageDigest"] != digest or data["selectedGate"] != args.gate:
        raise ValueError("Wrong candidate or selected gate")
    if data["commandAvailable"] != (args.gate <= 4):
        raise ValueError("Unexpected command availability")


def verify_files(folder, data):
    files = ["dashboard.png", "selected-gate.png", "assertions.json"]
    for name in files[:2]:
        if not (folder / name).read_bytes().startswith(b"\x89PNG\r\n\x1a\n"):
            raise ValueError(f"Invalid snapshot {name}")
    if sha(folder / files[0]) == sha(folder / files[1]):
        raise ValueError("Gate detail did not change the rendered dashboard")
    if data["commandAvailable"]:
        if not (folder / "clipboard.txt").read_text().strip():
            raise ValueError("Empty command")
        files.append("clipboard.txt")
    return {name: sha(folder / name) for name in files}


def manifest(args, source, bundle, folder):
    data = json.loads((folder / "assertions.json").read_text())
    verify_decisions(args, data)
    files = verify_files(folder, data)
    if source_identity() != source:
        raise ValueError("Source changed during verification")
    return dict(schemaVersion=1, evidence="simulated native XCTest snapshots", source=source,
                testBinarySHA256=sha(bundle / "Contents/MacOS/SkillsBarPackageTests"),
                fixture=args.fixture, appearance=args.appearance, gate=args.gate,
                selected=data["gates"][args.gate - 1], posture=data["posture"],
                clipboard="in-memory test pasteboard, fixture root redacted" if data["commandAvailable"] else "no command",
                artifactsSHA256=files)


def main():
    args = arguments()
    source = source_identity()
    bundle = build(args.build_path.resolve())
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.output.parent.resolve()) as scratch:
        folder = Path(scratch) / "capture"
        folder.mkdir()
        render(bundle, args, folder)
        report = manifest(args, source, bundle, folder)
        (folder / "manifest.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
        folder.rename(args.output)
    print(args.output / "manifest.json")


if __name__ == "__main__":
    main()
