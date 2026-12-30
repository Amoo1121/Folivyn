#!/usr/bin/env python3
"""Measure visible AppKit draws in an isolated diagnostic build on macOS."""

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
from datetime import datetime, timezone
import time

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build" / "WindowChecks"
DATA = {
    "csv": ("table-5m.csv", 5 << 20),
    "json": ("tree-1m.json", 1 << 20),
    "log": ("log-100m.log", 100 << 20),
}


def checksum(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def build():
    if Path("/Applications/Xcode.app/Contents/Developer").is_dir():
        os.environ.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    command = ["swift", "build", "-c", "release", "--scratch-path", BUILD,
               "--disable-automatic-resolution", "-Xswiftc", "-DFOLIVYN_WINDOW_CHECKS",
               "-Xswiftc", "-warnings-as-errors"]
    subprocess.run(command, cwd=ROOT, check=True)
    binaries = Path(subprocess.check_output(command + ["--show-bin-path"], cwd=ROOT, text=True).strip())
    app = BUILD / "WindowChecks.app"
    info = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
    for key in ["CFBundleDocumentTypes", "UTImportedTypeDeclarations"]:
        info.pop(key, None)
    info.update(CFBundleIdentifier="io.github.amoo1121.Folivyn.WindowChecks",
                CFBundleName="WindowChecks", CFBundleDisplayName="WindowChecks")
    if app.exists():
        shutil.rmtree(app)
    contents = app / "Contents"
    (contents / "MacOS").mkdir(parents=True)
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    executable = contents / "MacOS/Folivyn"
    shutil.copy2(binaries / "Folivyn", executable)
    # The title bar and launch hint should load the same art as the release.
    (contents / "Resources").mkdir()
    with tempfile.TemporaryDirectory(dir=BUILD) as scratch:
        icons = Path(scratch) / "Folivyn.iconset"
        subprocess.run(["xcrun", "swift", ROOT / "scripts/DrawIcon.swift", icons], check=True)
        subprocess.run(["iconutil", "-c", "icns", icons, "-o",
                        contents / "Resources" / info["CFBundleIconFile"]], check=True)
    for module in ("EditorCore", "EditorUI"):
        bundle = "Folivyn_" + module + ".bundle"
        shutil.copytree(binaries / bundle, contents / "Resources" / bundle)
    subprocess.run(["strip", "-x", executable], check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", app], check=True)
    return executable


def measure(mode, executable, folder):
    # macOS Python's monotonic() may have a process-local epoch.
    env = dict(os.environ, FOLIVYN_CHECK_MODE=mode, FOLIVYN_CHECK_DIRECTORY=str(folder),
               FOLIVYN_RECOVERY_DIRECTORY=str(folder / ("recovery-" + mode)))
    command = ["/usr/bin/sandbox-exec", "-p", "(version 1) (allow default) (deny network*)",
               executable, "-AppleLanguages", "(en)"]
    env["FOLIVYN_CHECK_ORIGIN"] = str(time.clock_gettime_ns(time.CLOCK_UPTIME_RAW))
    timeout = 300 if mode == "keys" else (60 if mode in DATA else 25)
    result = subprocess.run(command, env=env, text=True, check=True, stdout=subprocess.PIPE, timeout=timeout)
    records = [line.split() for line in result.stdout.splitlines() if line.startswith("MEASURE ")]
    if len(records) != (1 if mode == "cold" else 30) or any(
            len(r) != 4 or r[1] != mode or int(r[2]) != i or int(r[3]) <= 0
            for i, r in enumerate(records, 1)):
        raise RuntimeError("Incomplete window measurement")
    phases = {}
    if mode == "keys":
        for row in result.stdout.splitlines():
            if row.startswith("PHASES "):
                _, index, arrival, handled, draw = row.split()
                values = [int(arrival), int(handled), int(draw)]
                if sum(values) != int(records[int(index) - 1][3]):
                    raise RuntimeError("Key intervals must add up to the original event duration")
                phases[index] = [v / 1e6 for v in values]
    return [int(row[3]) / 1e6 for row in records], phases


def check_drag(source, executable, folder):
    names = ("sample.py", "sample.csv", "sample.json")
    for name in names:
        shutil.copyfile(source / name, folder / name)
    env = dict(os.environ, FOLIVYN_CHECK_MODE="drop", FOLIVYN_CHECK_DIRECTORY=str(folder),
               FOLIVYN_RECOVERY_DIRECTORY=str(folder / "recovery"))
    print("Drag each blue source onto the editor, check the three tabs, then quit WindowChecks.", flush=True)
    result = subprocess.run(["/usr/bin/sandbox-exec", "-p", "(version 1) (allow default) (deny network*)",
                             executable, "-AppleLanguages", "(en)"], env=env, text=True,
                            stdout=subprocess.PIPE, check=True, timeout=300)
    records = [line for line in result.stdout.splitlines() if line.startswith("DROP ")]
    print(records)
    if not {"DROP 1 copied", "DROP 2 copied"}.issubset(records):
        raise RuntimeError("Both file drags must complete as a copy")
    for name in names:
        if checksum(source / name) != checksum(folder / name):
            raise RuntimeError("A sample file changed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("fixtures", type=Path)
    parser.add_argument("--mode", choices=["cold", "warm", "edits", "keys", "suite", "data", "drop", *DATA], default="suite")
    args = parser.parse_args()
    executable = build()
    modes = ["cold", "warm", "edits"] if args.mode == "suite" else [args.mode]
    if args.mode == "data":
        modes = list(DATA)
    with tempfile.TemporaryDirectory(dir=BUILD) as scratch:
        folder = Path(scratch)
        if args.mode == "drop":
            return check_drag(args.fixtures, executable, folder)
        report = {"sha256": {}, "trials": {}, "date": datetime.now(timezone.utc).isoformat()}
        files = [DATA[m] for m in modes if m in DATA]
        for name, size in files or [("source-1048576.py", 1 << 20), ("ordinary-10m.py", 10 << 20)]:
            source = args.fixtures / name
            if not source.is_file() or source.stat().st_size != size:
                raise ValueError("Unexpected benchmark fixture")
            shutil.copyfile(source, folder / name)
            report["sha256"][name] = checksum(folder / name)
        if "warm" in modes:
            for index in range(30):
                shutil.copyfile(folder / "source-1048576.py", folder / f"sample-{index}.py")
        for name, _ in files:
            shutil.copyfile(folder / name, folder / ("other-" + name))
        for mode in modes:
            if mode == "keys":
                print("In WindowChecks, type 30 printable keys individually. Wait between each key.", flush=True)
            load = os.getloadavg()
            times = []
            for _ in range(30 if mode == "cold" else 1):
                durations, phases = measure(mode, executable, folder)
                times += durations
            ordered = sorted(times)
            summary = {label: round(ordered[math.ceil(len(times) * q) - 1], 3)
                       for label, q in [("p50", .5), ("p95", .95), ("max", 1)]}
            print(mode, "ms", summary, flush=True)
            report["trials"][mode] = dict(ms=times, summary=summary, load=load)
            if mode == "keys":
                # Reentrant draws can finish before keyDown returns. Such
                # events remain in the main set, with no phase breakdown.
                report["key_phases_ms"] = dict(columns=["delivery", "keyDown", "after_keyDown"], rows=phases)
            (BUILD / f"{args.mode}.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
