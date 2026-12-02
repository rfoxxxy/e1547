"""Apple command-line tools for unattended CI; interactive work uses Xcode MCP."""
import json
import subprocess

SDK_VERSION = "27.1"


def require_sdk():
    for platform in ("iphoneos", "iphonesimulator"):
        version = subprocess.check_output(
            ["xcrun", "--sdk", platform, "--show-sdk-version"], text=True).strip()
        if version != SDK_VERSION:
            raise RuntimeError(f"Select Xcode with {platform} SDK {SDK_VERSION}; found {version}.")


def existing_simulator(runtime, simulator_id=None):
    listing = json.loads(subprocess.check_output(
        ["xcrun", "simctl", "list", "devices", "available", "--json"], text=True))
    runtime_id = "com.apple.CoreSimulator.SimRuntime.iOS-" + runtime.replace(".", "-")
    model = "iPhone 16 Pro" if runtime == "18.6" else "iPhone 17 Pro"
    candidates = [device for device in listing.get("devices", {}).get(runtime_id, [])
                  if device.get("isAvailable") and
                  (device["udid"] == simulator_id if simulator_id else device["name"] == model)]
    if len(candidates) != 1:
        raise RuntimeError(
            f"Select one existing {model} on iOS {runtime} with --simulator-id; "
            f"found {len(candidates)} matches. No simulator is created or reset.")
    return candidates[0]
