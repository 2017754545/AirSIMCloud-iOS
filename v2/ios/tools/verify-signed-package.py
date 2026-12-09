"""Verify the locally signed IPA on a GitHub macOS runner without importing a private key."""
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import stat
import subprocess
import sys
import tempfile
import zipfile


def require(condition, message):
    if not condition:
        raise ValueError(message)


def command(*arguments):
    result = subprocess.run(arguments, capture_output=True, check=False)
    # Never print raw profile, entitlement or tool output: it may contain device identifiers.
    require(result.returncode == 0, f"{arguments[0]} verification command failed")
    return result.stdout


def verify(source, expected):
    require(re.fullmatch(r"[0-9a-f]{64}", expected), "invalid expected digest")
    require(source.stat().st_size <= 256 * 1024 * 1024, "package too large")
    actual = hashlib.sha256(source.read_bytes()).hexdigest()
    require(actual == expected, "signed package digest mismatch")
    with tempfile.TemporaryDirectory(prefix="airsim-signed-check-") as temporary:
        root = Path(temporary)
        with zipfile.ZipFile(source) as archive:
            entries = archive.infolist()
            require(len(entries) <= 20000 and sum(x.file_size for x in entries) <= 512 * 1024 * 1024, "package expands beyond limit")
            for entry in entries:
                path = PurePosixPath(entry.filename)
                require(not path.is_absolute() and ".." not in path.parts and "\\" not in entry.filename, "unsafe package path")
                require(not stat.S_ISLNK(entry.external_attr >> 16), "unexpected symbolic link")
            archive.extractall(root)
            for entry in entries:
                target = root.joinpath(*PurePosixPath(entry.filename).parts)
                mode = (entry.external_attr >> 16) & 0o777
                if mode:
                    os.chmod(target, mode)
        apps = list((root / "Payload").glob("*.app"))
        require(len(apps) == 1, "expected one main app")
        app = apps[0]
        info = plistlib.loads((app / "Info.plist").read_bytes())
        require(info["CFBundleIdentifier"] == "com.starryxhs.airsim", "bundle ID changed")
        require(not (app / "Watch").exists(), "Watch target is not supported")
        command("codesign", "--verify", "--deep", "--strict", str(app))
        entitlement_data = command("codesign", "--display", "--entitlements", ":-", str(app))
        entitlements = plistlib.loads(entitlement_data)
        profile = plistlib.loads(command("security", "cms", "-D", "-i", str(app / "embedded.mobileprovision")))
        allowed = profile["Entitlements"]
        require(profile["ExpirationDate"].replace(tzinfo=timezone.utc) > datetime.now(timezone.utc), "profile expired")
        expected_id = "77NNLP7P42.com.starryxhs.airsim"
        require(allowed.get("application-identifier") == expected_id and entitlements.get("application-identifier") == expected_id, "application entitlement mismatch")
        require(entitlements.get("com.apple.developer.team-identifier") == "77NNLP7P42", "team mismatch")
        require(entitlements.get("aps-environment") == allowed.get("aps-environment"), "push environment mismatch")
        require(entitlements.get("get-task-allow", False) == allowed.get("get-task-allow", False), "debug entitlement mismatch")
        domains = entitlements.get("com.apple.developer.associated-domains", [])
        require(domains == ["webcredentials:airsim.bg5ipl.top"], "password autofill domain mismatch")
        permission = allowed.get("com.apple.developer.associated-domains")
        require(permission == "*" or permission == domains or (isinstance(permission, list) and "*" in permission), "profile cannot authorize password autofill")
        prefix = root / "signer-"
        command("codesign", "--display", "--extract-certificates=" + str(prefix), str(app))
        leaf = Path(str(prefix) + "0").read_bytes()
        require(leaf in profile["DeveloperCertificates"], "signature certificate is absent from provisioning profile")
        command("openssl", "x509", "-inform", "DER", "-in", str(prefix) + "0", "-checkend", "0", "-noout")
        extensions = []
        for extension in app.rglob("*.appex"):
            require(extension.parent == app / "PlugIns", "unexpected nested extension")
            extension_info = plistlib.loads((extension / "Info.plist").read_bytes())
            identifier = extension_info["CFBundleIdentifier"]
            require(identifier == "com.starryxhs.airsim.widgets", "unexpected extension bundle ID")
            require(extension_info.get("NSExtension", {}).get("NSExtensionPointIdentifier") == "com.apple.widgetkit-extension", "unexpected extension type")
            require(extension_info["CFBundleVersion"] == info["CFBundleVersion"] and
                    extension_info["CFBundleShortVersionString"] == info["CFBundleShortVersionString"], "extension version mismatch")
            command("codesign", "--verify", "--strict", str(extension))
            extension_entitlements = plistlib.loads(command("codesign", "--display", "--entitlements", ":-", str(extension)))
            extension_profile = plistlib.loads(command("security", "cms", "-D", "-i", str(extension / "embedded.mobileprovision")))
            extension_allowed = extension_profile["Entitlements"]
            extension_id = "77NNLP7P42." + identifier
            require(extension_profile["ExpirationDate"].replace(tzinfo=timezone.utc) > datetime.now(timezone.utc), "extension profile expired")
            require(extension_allowed.get("application-identifier") == extension_id and
                    extension_entitlements.get("application-identifier") == extension_id, "extension provisioning ID mismatch")
            require(extension_profile.get("TeamIdentifier") == profile.get("TeamIdentifier") == ["77NNLP7P42"] and
                    extension_entitlements.get("com.apple.developer.team-identifier") == "77NNLP7P42", "extension team mismatch")
            require(extension_entitlements.get("get-task-allow", False) == extension_allowed.get("get-task-allow", False) ==
                    allowed.get("get-task-allow", False), "extension signing mode mismatch")
            require(extension_profile.get("ProvisionsAllDevices", False) == profile.get("ProvisionsAllDevices", False) and
                    set(profile.get("ProvisionedDevices", [])).issubset(set(extension_profile.get("ProvisionedDevices", []))), "extension does not cover main app devices")
            require(set(extension_entitlements).issubset({"application-identifier", "com.apple.developer.team-identifier",
                    "get-task-allow", "keychain-access-groups"}), "unexpected extension entitlement")
            groups = extension_entitlements.get("keychain-access-groups", [])
            permissions = extension_allowed.get("keychain-access-groups", [])
            require(groups == [extension_id] and all(x in permissions or "77NNLP7P42.*" in permissions for x in groups), "extension keychain permission mismatch")
            extension_prefix = root / "extension-signer-"
            command("codesign", "--display", "--extract-certificates=" + str(extension_prefix), str(extension))
            extension_leaf = Path(str(extension_prefix) + "0").read_bytes()
            require(extension_leaf == leaf and extension_leaf in extension_profile["DeveloperCertificates"], "extension certificate mismatch")
            extensions.append({"bundle_id": identifier, "signature_verified": True,
                "profile_expires_at": extension_profile["ExpirationDate"].isoformat() + "Z",
                "registered_device_count": len(extension_profile.get("ProvisionedDevices", []))})
        require(len(extensions) <= 1, "duplicate widget extensions")
        build = int(info["CFBundleVersion"])
        if 200104 <= build <= 200105:
            require(len(extensions) == 1, "widget extension missing from this build")
        elif build >= 200106:
            require(not extensions, "widget extension is not part of this release")
        return {
            "sha256": actual, "bundle_id": info["CFBundleIdentifier"],
            "signer_sha256": hashlib.sha256(leaf).hexdigest(),
            "version": info["CFBundleShortVersionString"], "build": info["CFBundleVersion"],
            "minimum_ios": info["MinimumOSVersion"], "signature_verified": True,
            "profile_expires_at": profile["ExpirationDate"].isoformat() + "Z",
            "registered_device_count": len(profile.get("ProvisionedDevices", [])),
            "push_environment": entitlements.get("aps-environment"),
            "password_autofill_domains": domains,
            "extensions": extensions,
            "installation_on_test_device_verified": False,
        }


if __name__ == "__main__":
    try:
        report = verify(Path(sys.argv[1]), sys.argv[2])
        Path(sys.argv[3]).write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print("Signed package signature, profile and exact bundle ID verified; device installation remains untested.")
    except (ValueError, KeyError, OSError, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        print(f"Signed package verification failed: {type(error).__name__}", file=sys.stderr)
        sys.exit(1)
