#!/usr/bin/env python3
"""Run native Android tests on one explicitly selected device; never reset its data.

CI defaults to --skip-saf. For local SAF acceptance, first select a folder in
the app's native DocumentsUI, then use --include-saf. No URI grants are invented.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = "cc.neonteam.e1547"
RUNNER = PACKAGE + ".test/androidx.test.runner.AndroidJUnitRunner"
PERMISSION = "android.permission.POST_NOTIFICATIONS"
DENIED = PACKAGE + ".follows.NotificationDeliveryTest#deniedPermissionKeepsCountersWithoutADeferredAlertBacklog"
SAF = [PACKAGE + ".tasks.DownloadSafTest", PACKAGE + ".tasks.FileArtifactRecoveryTest"]


def parse_instrumentation(text, returncode):
    """AndroidJUnitRunner status codes, not adb's often-successful exit status.

    Verified against runner 1.7.0 InstrumentationResultPrinter and RunnerArgs.
    https://github.com/android/android-test/blob/main/runner/android_junit_runner/java/androidx/test/internal/runner/listener/InstrumentationResultPrinter.java
    """
    bundle, records, totals = {}, [], set()
    for line in text.splitlines():
        if line.startswith("INSTRUMENTATION_STATUS: "):
            key, _, value = line.removeprefix("INSTRUMENTATION_STATUS: ").partition("=")
            bundle[key] = value
            if key == "numtests":
                totals.add(int(value))
        elif line.startswith("INSTRUMENTATION_STATUS_CODE: "):
            code = int(line.rsplit(":", 1)[1])
            if code != 1:
                records.append({"test": bundle.get("class", "") + "#" + bundle.get("test", ""), "code": code})
            bundle = {}
    counts = {
        "passed": sum(row["code"] == 0 for row in records),
        "failed": sum(row["code"] in (-1, -2) for row in records),
        "skipped": sum(row["code"] in (-3, -4) for row in records),
    }
    complete = (len(totals) == 1 and next(iter(totals), 0) == len(records) and bool(records)
                and all(row["test"] != "#" and row["code"] in (0, -1, -2, -3, -4) for row in records))
    success = (returncode == 0 and complete and counts["failed"] == 0
               and re.search(r"^OK \(\d+ tests?\)$", text, re.MULTILINE) is not None
               and re.search(r"^INSTRUMENTATION_CODE: -1\s*$", text, re.MULTILINE) is not None
               and "INSTRUMENTATION_FAILED:" not in text and "INSTRUMENTATION_ABORTED:" not in text)
    return {**counts, "success": success, "complete": complete, "declared": sorted(totals), "tests": records}


class Device:
    def __init__(self, adb, serial):
        self.prefix = [adb, "-s", serial]

    def run(self, *args, log=None):
        command = [*self.prefix, *map(str, args)]
        if log:
            with log.open("w") as output:
                result = subprocess.run(command, stdout=output, stderr=subprocess.STDOUT)
            return result.returncode
        return subprocess.check_output(command, text=True, stderr=subprocess.STDOUT)

    def notification_permission(self):
        output = self.run("shell", "dumpsys", "package", PACKAGE)
        match = re.search(r"android\.permission\.POST_NOTIFICATIONS: granted=(true|false)", output)
        if not match:
            raise RuntimeError("Cannot determine the app's notification permission; no permission will be changed.")
        return match[1] == "true"

    def set_notification_permission(self, granted):
        self.run("shell", "pm", "grant" if granted else "revoke", PACKAGE, PERMISSION)
        if self.notification_permission() != granted:
            raise RuntimeError("Notification permission did not reach the requested test state.")

    def has_persisted_write_grant(self):
        # Read only: the app/test still verifies its configured directory and
        # actual provider access. Do not print unrelated packages' URI grants.
        output = self.run("shell", "dumpsys", "activity", "permissions")
        for block in output.split("UriPermission{")[1:]:
            if re.search(r"targetPkg=" + re.escape(PACKAGE) + r"(?:\s|$)", block):
                persisted = re.search(r"persisted=0x([0-9a-fA-F]+)", block)
                if persisted and int(persisted[1], 16) & 2:
                    return True
        return False


def instrument(device, output, name, filters, expected_only=None):
    log = output / (name + ".log")
    print(f"Running {name}; instrumentation log: {log}", flush=True)
    started = device.run("shell", "date '+%m-%d %H:%M:%S.000'").strip()
    code = device.run("shell", "am", "instrument", "-w", "-r", *filters, RUNNER, log=log)
    result = {"phase": name, "log": str(log), **parse_instrumentation(log.read_text(), code)}
    if expected_only and (result["passed"] != 1 or [row["test"] for row in result["tests"]] != [expected_only]):
        result["success"] = False
    if not result["success"]:
        # Device log of this phase only, for diagnosing failures on CI emulators.
        logcat = output / (name + "-logcat.txt")
        device.run("logcat", "-d", "-v", "threadtime", "-T", started, log=logcat)
        result["logcat"] = str(logcat)
    print(f"{name}: {result['passed']} passed, {result['failed']} failed, {result['skipped']} skipped; "
          f"{'PASS' if result['success'] else 'FAIL/incomplete'}", flush=True)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial", required=True, help="Exact adb serial, e.g. emulator-5554; never auto-selects a device.")
    saf = parser.add_mutually_exclusive_group()
    saf.add_argument("--skip-saf", dest="include_saf", action="store_false", help="CI default: explicitly exclude the two manual DocumentsUI-grant classes.")
    saf.add_argument("--include-saf", action="store_true", help="Local acceptance only, after a real folder grant in app Settings.")
    parser.set_defaults(include_saf=False)
    parser.add_argument("--reuse-apks", action="store_true", help="Skip Gradle and install existing matching app/test APKs.")
    parser.add_argument("--app-apk", type=Path, default=ROOT / "androidApp/build/outputs/apk/debug/androidApp-debug.apk")
    parser.add_argument("--test-apk", type=Path, default=ROOT / "androidApp/build/outputs/apk/androidTest/debug/androidApp-debug-androidTest.apk")
    parser.add_argument("--output", type=Path, help="New result directory; existing directories are not overwritten.")
    args = parser.parse_args()
    sdk_path = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    adb = str(Path(sdk_path) / "platform-tools/adb") if sdk_path else shutil.which("adb")
    if not adb:
        parser.error("Set ANDROID_HOME/ANDROID_SDK_ROOT or put adb on PATH.")
    output = args.output or ROOT / "artifacts" / ("android-runtime-" + re.sub(r"[^\w.-]", "_", args.serial)
                                                   + "-" + datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ"))
    output = output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    device = Device(adb, args.serial)
    summary = {"serial": args.serial, "saf": "included after real DocumentsUI grant" if args.include_saf else "excluded: manual DocumentsUI grant required",
               "excludedClasses": [] if args.include_saf else SAF, "phases": [], "success": False}
    original_permission = None
    installed = False
    try:
        if device.run("get-state").strip() != "device":
            raise RuntimeError("The explicitly selected device is not ready.")
        sdk = int(device.run("shell", "getprop", "ro.build.version.sdk").strip())
        summary["api"] = sdk
        if sdk < 32:
            raise RuntimeError("This app requires API32 or newer.")
        if not args.reuse_apks:
            print("Building matching Debug app/test APKs", flush=True)
            with (output / "build.log").open("w") as log:
                subprocess.run([str(ROOT / "scripts/gradle.sh"), ":androidApp:assembleDebug", ":androidApp:assembleDebugAndroidTest"],
                               cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
        summary["apks"] = []
        for kind, apk in (("app", args.app_apk), ("test", args.test_apk)):
            apk = apk.resolve()
            summary["apks"].append({"kind": kind, "path": str(apk), "sha256": hashlib.sha256(apk.read_bytes()).hexdigest()})
            if device.run("install", "-r", apk, log=output / ("install-" + kind + ".log")) != 0:
                raise RuntimeError(f"{kind} APK installation failed; see install log.")
        installed = True
        if RUNNER + " (target=" + PACKAGE + ")" not in device.run("shell", "pm", "list", "instrumentation"):
            raise RuntimeError("The expected runner/target pair is not installed.")
        if args.include_saf and not device.has_persisted_write_grant():
            raise RuntimeError("No persisted write grant. Choose a download folder in the app's real DocumentsUI, or use --skip-saf.")
        print(summary["saf"], flush=True)
        if sdk >= 33:
            original_permission = device.notification_permission()
            summary["originalNotificationPermission"] = original_permission
            device.set_notification_permission(True)
        excluded = [DENIED, *([] if args.include_saf else SAF)]
        # RunnerArgs parses both class and notClass as comma-separated Class#method entries.
        baseline = instrument(device, output, "baseline", ["-e", "notClass", ",".join(excluded)])
        if any(row["test"] == DENIED or (not args.include_saf and row["test"].split("#")[0] in SAF) for row in baseline["tests"]):
            baseline["success"] = False
        summary["phases"].append(baseline)
        if sdk >= 33:
            device.set_notification_permission(False)
            summary["phases"].append(instrument(device, output, "notification-denied", ["-e", "class", DENIED], expected_only=DENIED))
        else:
            summary["notificationDeniedPhase"] = "not applicable: runtime POST_NOTIFICATIONS begins at API33"
        summary["success"] = all(phase["success"] for phase in summary["phases"])
    except (Exception, KeyboardInterrupt) as error:
        summary["error"] = str(error)
        print(f"Android validation failed: {error}", file=sys.stderr)
    finally:
        if original_permission is not None:
            try:
                device.set_notification_permission(original_permission)
                summary["notificationPermissionRestored"] = True
            except Exception as error:
                summary["success"] = False
                summary["permissionRestoreError"] = str(error)
        if installed:
            try:
                device.run("shell", "am", "start", "-n", PACKAGE + "/.MainActivity")
            except Exception as error:
                summary["success"] = False
                summary["uiRestoreError"] = str(error)
        (output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(f"Result: {output / 'summary.json'}", flush=True)
    return 0 if summary["success"] else 1


if __name__ == "__main__":
    sys.exit(main())
