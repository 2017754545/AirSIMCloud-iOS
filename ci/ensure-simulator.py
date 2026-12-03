"""Require the requested physical model on iOS 27+, creating its simulator if needed."""
import json, os, subprocess, sys
from pathlib import Path

def run(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True).strip()

def version(value):
    return tuple(int(x) for x in value.split("."))

def main():
    model = os.environ.get("AIRSIM_SIMULATOR_MODEL", "iPhone 16 Pro Max")
    minimum = version(os.environ.get("AIRSIM_MINIMUM_SIMULATOR_OS", "27.0"))
    runtimes = [r for r in json.loads(run("list", "runtimes", "-j"))["runtimes"]
                if r.get("isAvailable") and ".iOS-" in r["identifier"] and version(r["version"]) >= minimum]
    if not runtimes:
        raise RuntimeError("No available iOS 27+ runtime; old simulator screenshots are not accepted")
    devices = json.loads(run("list", "devices", "available", "-j"))["devices"]
    device_types = json.loads(run("list", "devicetypes", "-j"))["devicetypes"]
    kind = next((t for t in device_types if t["name"] == model), None)
    if kind is None:
        raise RuntimeError("Requested iPhone model is not supported by this Xcode installation")
    failure = None
    for runtime in sorted(runtimes, key=lambda r: version(r["version"]), reverse=True):
        selected = next((d for d in devices.get(runtime["identifier"], []) if d["name"] == model and d.get("isAvailable", True)), None)
        if selected is None:
            try:
                udid = run("create", model, kind["identifier"], runtime["identifier"])
            except subprocess.CalledProcessError as error:
                failure = error
                continue
        else:
            udid = selected["udid"]
        Path("build").mkdir(exist_ok=True)
        Path("build/simulator-identity.json").write_text(json.dumps({"model": model, "udid": udid,
            "runtime": runtime["identifier"], "os_version": runtime["version"], "minimum_required": list(minimum)}, indent=2))
        print(udid)
        return
    raise RuntimeError("Unable to create requested device on an iOS 27+ runtime") from failure

if __name__ == "__main__":
    main()
