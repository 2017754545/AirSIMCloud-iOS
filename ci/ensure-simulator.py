"""Require the requested physical model on iOS 27+, creating its simulator if needed."""
import json, os, subprocess, sys
from pathlib import Path

def run(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True,timeout=60).strip()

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
    identity_path=Path("build/simulator-identity.json")
    job_identity=os.environ.get("GITHUB_RUN_ID","")+":"+os.environ.get("GITHUB_RUN_ATTEMPT","")
    # A self-hosted runner may retain an unhealthy simulator from an earlier
    # job. Reuse only the device created by this attempt, never another job's.
    if identity_path.exists():
        prior=json.loads(identity_path.read_text())
        if prior.get("job_identity")==job_identity and prior.get("model")==model:
            for runtime in runtimes:
                if prior.get("runtime")==runtime["identifier"] and any(d["udid"]==prior.get("udid") for d in devices.get(runtime["identifier"],[])):
                    print(prior["udid"]);return
    failure = None
    for runtime in sorted(runtimes, key=lambda r: version(r["version"]), reverse=True):
        selected = None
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
            "runtime": runtime["identifier"], "os_version": runtime["version"], "minimum_required": list(minimum),"job_identity":job_identity}, indent=2))
        print(udid)
        return
    raise RuntimeError("Unable to create requested device on an iOS 27+ runtime") from failure

if __name__ == "__main__":
    main()
