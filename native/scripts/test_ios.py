#!/usr/bin/env python3
"""Run native XCTest against an existing simulator and local fixtures."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time
import urllib.request
from datetime import datetime, timezone
from ios_toolchain import existing_simulator, require_sdk, SDK_VERSION

ROOT = Path(__file__).resolve().parents[1]

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--runtime", default="27.0")
    parser.add_argument("--simulator-id", help="Use this existing simulator; its runtime must match --runtime.")
    parser.add_argument("--scheme", choices=("E1547", "E1547-UI"), default="E1547")
    parser.add_argument("--derived-data-path", type=Path, default=ROOT / "iosApp/DerivedData")
    parser.add_argument("--external-server", action="store_true")
    args = parser.parse_args()
    env = dict(os.environ, SKIP_KOTLIN_BUILD="YES")
    require_sdk()
    device = existing_simulator(args.runtime, args.simulator_id)
    server = None
    try:
        if not args.external_server:
            server = subprocess.Popen(["python3", str(ROOT / "scripts/fixture_server.py")])
        for _ in range(50):
            if server is not None and server.poll() is not None:
                raise RuntimeError("Fixture server failed to start (port 18087 must be free).")
            try:
                with urllib.request.urlopen("http://127.0.0.1:18087/posts/1.json", timeout=1) as response:
                    assert json.load(response)["id"] == 1
                break
            except (OSError, ValueError):
                time.sleep(0.1)
        else:
            raise RuntimeError("Fixture server did not become ready.")
        artifacts = ROOT / "artifacts"
        suffix = "-ui" if args.scheme == "E1547-UI" else ""
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
        destination = artifacts / f"ios-{args.runtime}{suffix}-{stamp}"
        destination.mkdir(parents=True)
        bundle = destination / "Tests.xcresult"
        log = destination / "build.log"
        command = ["xcrun", "xcodebuild", "test", "-project", str(ROOT / "iosApp/E1547.xcodeproj"),
                   "-scheme", args.scheme, "-destination", f"platform=iOS Simulator,id={device['udid']}",
                   "-derivedDataPath", str(args.derived_data_path), "-resultBundlePath", str(bundle),
                   "SKIP_KOTLIN_BUILD=YES", f"SDKROOT=iphonesimulator{SDK_VERSION}",
                   "-parallel-testing-enabled", "NO", "-maximum-concurrent-test-simulator-destinations", "1"]
        with log.open("w") as output:
            result = subprocess.run(command, env=env, text=True, stdout=output, stderr=subprocess.STDOUT)
        report = {"runtime": args.runtime, "sdk": SDK_VERSION, "device": device,
                  "returnCode": result.returncode, "buildLogPath": str(log), "xcresultPath": str(bundle)}
        if bundle.exists():
            summary = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "summary",
                                      "--path", str(bundle)], text=True, capture_output=True)
            if summary.returncode == 0:
                report["tests"] = json.loads(summary.stdout)
        (destination / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
        print(f"Test results: {destination}")
        if result.returncode:
            # Name the failures in the console; the result bundle itself is too large to fetch for that.
            failures = [line.strip() for line in log.read_text(errors="replace").splitlines()
                        if ("error: -[" in line or "' failed (" in line) and "Test" in line]
            for line in dict.fromkeys(failures):
                print(line[:400])
            raise SystemExit(result.returncode)
        summary = report.get("tests", {})
        if summary.get("failedTests", 0):
            raise SystemExit("The Xcode result bundle contains failed tests.")
        if not summary.get("passedTests", 0):
            raise SystemExit("No passing tests were recorded in the Xcode result bundle.")
    finally:
        if server is not None:
            server.terminate()
            server.wait(timeout=5)

if __name__ == "__main__":
    main()
