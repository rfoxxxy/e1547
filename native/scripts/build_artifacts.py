#!/usr/bin/env python3
"""Generate independent native artifacts without signing in or publishing."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import zipfile
from ios_toolchain import existing_simulator, require_sdk, SDK_VERSION

ROOT = Path(__file__).resolve().parents[1]


def run(command, log):
    print("Running " + " ".join(map(str, command)), flush=True)
    with log.open("w") as output:
        subprocess.run(list(map(str, command)), cwd=ROOT, stdout=output,
                       stderr=subprocess.STDOUT, check=True)


def android(output):
    run([ROOT / "scripts/gradle.sh", ":androidApp:assembleDebug",
         ":androidApp:assembleRelease", ":androidApp:bundleRelease",
         ":androidApp:lintRelease"], output / "android-build.log")
    outputs = ROOT / "androidApp/build/outputs"
    files = [outputs / "apk/debug/androidApp-debug.apk",
             outputs / "apk/release/androidApp-release-unsigned.apk",
             outputs / "bundle/release/androidApp-release.aab"]
    for source in files:
        shutil.copy2(source, output / source.name)
    with zipfile.ZipFile(files[1]) as apk:
        abis = sorted({name.split("/")[1] for name in apk.namelist() if name.startswith("lib/")})
    if not {"arm64-v8a", "armeabi-v7a"}.issubset(abis):
        raise RuntimeError(f"Release APK lost a required reference ABI: {abis}")
    metadata = android_package(files[1])
    if metadata["applicationID"] != "cc.neonteam.e1547" or metadata["minSDK"] != 32 or metadata["targetSDK"] != 37:
        raise RuntimeError(f"Unexpected release application identifier or SDK bounds: {metadata}")
    return {**metadata, "releaseSigning": "unsigned", "abis": abis}


def android_package(apk):
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    properties = ROOT / "local.properties"
    if not sdk and properties.exists():
        for line in properties.read_text().splitlines():
            if line.startswith("sdk.dir="):
                sdk = line.partition("=")[2].strip().replace(r"\ ", " ").replace(r"\:", ":")
                break
    if not sdk:
        raise RuntimeError("Set ANDROID_HOME or sdk.dir in native/local.properties to inspect the built APK.")
    aapt = Path(sdk) / "build-tools/37.0.0/aapt2"
    badging = subprocess.check_output([str(aapt), "dump", "badging", str(apk)], text=True)
    package = re.search(r"^package: name='([^']+)' versionCode='([^']+)' versionName='([^']*)'", badging, re.MULTILINE)
    minimum = re.search(r"^minSdkVersion:'(\d+)'", badging, re.MULTILINE)
    target = re.search(r"^targetSdkVersion:'(\d+)'", badging, re.MULTILINE)
    if not package or not minimum or not target:
        raise RuntimeError("Could not read required package metadata from the built APK.")
    return {"applicationID": package[1], "build": package[2], "version": package[3],
            "minSDK": int(minimum[1]), "targetSDK": int(target[1])}


def ios(output, simulator_id, runtime, derived_data):
    require_sdk()
    selected = existing_simulator(runtime, simulator_id)["udid"]
    run([ROOT / "scripts/gradle.sh", ":shared-api:linkReleaseFrameworkIosArm64",
         ":shared-api:linkReleaseFrameworkIosSimulatorArm64"], output / "ios-frameworks.log")
    common = ["xcrun", "xcodebuild", "-project", str(ROOT / "iosApp/E1547.xcodeproj"),
              "-scheme", "E1547", "-configuration", "Release"]
    derived = derived_data.resolve() if derived_data else output / "DerivedData"
    archive = output / "E1547-unsigned.xcarchive"
    device_frameworks = ROOT / "shared-api/build/bin/iosArm64/releaseFramework"
    simulator_frameworks = ROOT / "shared-api/build/bin/iosSimulatorArm64/releaseFramework"
    # Verify the archive's actual contents, not just the build exit status.
    run([*common, "-destination", "generic/platform=iOS", "-derivedDataPath", str(derived),
           "SKIP_KOTLIN_BUILD=YES", "CODE_SIGNING_ALLOWED=NO",
           f"FRAMEWORK_SEARCH_PATHS={device_frameworks}",
           f"SDKROOT=iphoneos{SDK_VERSION}", "archive", "-archivePath", str(archive)],
          output / "ios-archive.log")
    with (archive / "Info.plist").open("rb") as source:
        archive_info = plistlib.load(source)
    if archive_info.get("ApplicationProperties", {}).get("ApplicationPath") != "Applications/E1547.app":
        raise RuntimeError("Xcode produced a generic archive rather than an application archive")
    app = archive / "Products/Applications/E1547.app"
    with (app / "Info.plist").open("rb") as source:
        info = plistlib.load(source)
    if info["CFBundleIdentifier"] != "me.alexsyw.e1547":
        raise RuntimeError("Archive contains an unexpected application identifier")
    run([*common, "build", "-destination", f"platform=iOS Simulator,id={selected}",
           "-derivedDataPath", str(derived), "SKIP_KOTLIN_BUILD=YES",
           f"FRAMEWORK_SEARCH_PATHS={simulator_frameworks}", "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES",
           f"SDKROOT=iphonesimulator{SDK_VERSION}"], output / "ios-simulator.log")
    simulator_app = derived / "Build/Products/Release-iphonesimulator/E1547.app"
    for product in (app, simulator_app):
        if (product / "media").exists():
            raise RuntimeError(f"Release product still contains Debug media fixtures: {product}")
    for source, name in [(archive, "E1547-unsigned.xcarchive.zip"),
                         (simulator_app, "E1547-simulator.app.zip")]:
        subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent",
                        str(source), str(output / name)], check=True)
    return {"applicationID": info["CFBundleIdentifier"], "version": info["CFBundleShortVersionString"],
            "build": info["CFBundleVersion"], "sdk": info.get("DTSDKName"),
            "deviceSigning": "unsigned", "simulatorRuntime": runtime}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=("android", "ios"))
    parser.add_argument("--output", type=Path, required=True, help="New artifact directory; existing outputs are not overwritten.")
    parser.add_argument("--simulator-id", help="Existing simulator used for compile only; no launch or reset.")
    parser.add_argument("--runtime", default="27.0")
    parser.add_argument("--derived-data-path", type=Path, help="Reuse an existing iOS build cache; never runs concurrently with tests using that path.")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    metadata = android(output) if args.platform == "android" else ios(output, args.simulator_id, args.runtime, args.derived_data_path)
    files = [path for path in output.iterdir() if path.suffix in {".apk", ".aab", ".zip"}]
    metadata["artifacts"] = []
    for path in sorted(files):
        with path.open("rb") as source:
            digest = hashlib.file_digest(source, "sha256").hexdigest()
        metadata["artifacts"].append({"file": path.name, "bytes": path.stat().st_size, "sha256": digest})
    metadata["published"] = False
    (output / "manifest.json").write_text(json.dumps(metadata, indent=2) + "\n")
    print(f"Artifacts and SHA-256 manifest: {output}")


if __name__ == "__main__":
    main()
