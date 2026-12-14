"""Adversarial package-policy tests. Apple signature verification is mocked here.

The separate macOS job must still verify the real IPA with codesign/security.
Fixtures contain invented identities and devices, never local signing material.
"""
from datetime import datetime, timedelta
import hashlib
import importlib.util
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch
import zipfile

spec = importlib.util.spec_from_file_location("package_verifier", Path(__file__).with_name("verify-signed-package.py"))
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)
MAIN = "com.starryxhs.airsim"
WIDGET = MAIN + ".widgets"
TEAM = "77NNLP7P42"


class PackagePolicyTests(unittest.TestCase):
    def check(self, *, widget=True, build="200104", identifier=WIDGET, widget_devices=None,
              widget_certificate=b"fixture-certificate", extra_entitlements=None, widget_build=None):
        def entitlements(bundle):
            value = {"application-identifier": TEAM + "." + bundle,
                "com.apple.developer.team-identifier": TEAM, "get-task-allow": False,
                "keychain-access-groups": [TEAM + "." + bundle]}
            if bundle == MAIN:
                value.update({"aps-environment": "development",
                    "com.apple.developer.associated-domains": ["webcredentials:airsim.bg5ipl.top"]})
            else:
                value.update(extra_entitlements or {})
            return value

        def profile(bundle):
            return {"Entitlements": entitlements(bundle), "TeamIdentifier": [TEAM],
                "ExpirationDate": datetime.now() + timedelta(days=5),
                "DeveloperCertificates": [b"fixture-certificate"],
                "ProvisionedDevices": ["fixture-device"] if bundle == MAIN or widget_devices is None else widget_devices}

        def command(*args):
            last = Path(args[-1])
            extension = ".appex" in str(last)
            bundle = identifier if extension else MAIN
            if args[0] == "security":
                return plistlib.dumps(profile(bundle))
            if args[0] == "codesign" and "--entitlements" in args:
                return plistlib.dumps(entitlements(bundle))
            for arg in args:
                if arg.startswith("--extract-certificates="):
                    Path(arg.split("=", 1)[1] + "0").write_bytes(widget_certificate if extension else b"fixture-certificate")
            return b""

        with tempfile.TemporaryDirectory() as temporary:
            source = Path(temporary) / "fixture.ipa"
            info = {"CFBundleIdentifier": MAIN, "CFBundleVersion": build,
                    "CFBundleShortVersionString": "2.0.0", "MinimumOSVersion": "18.0"}
            with zipfile.ZipFile(source, "w") as archive:
                archive.writestr("Payload/AirSIM.app/Info.plist", plistlib.dumps(info))
                if widget:
                    info = {**info, "CFBundleIdentifier": identifier, "CFBundleVersion": widget_build or build,
                        "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"}}
                    archive.writestr("Payload/AirSIM.app/PlugIns/Widgets.appex/Info.plist", plistlib.dumps(info))
            with patch.object(verifier, "command", side_effect=command):
                return verifier.verify(source, hashlib.sha256(source.read_bytes()).hexdigest())

    def test_known_main_app_remains_verifiable(self):
        report=self.check(widget=False, build="200103")
        self.assertEqual(report["extensions"], [])
        self.assertEqual(report["signer_sha256"],hashlib.sha256(b"fixture-certificate").hexdigest())

    def test_complete_fixture_requires_both_bundle_policies(self):
        self.assertEqual(self.check()["extensions"][0]["bundle_id"], WIDGET)

    def test_widget_cannot_be_stripped_from_new_build(self):
        with self.assertRaisesRegex(ValueError, "widget extension missing"):
            self.check(widget=False)

    def test_single_app_release_accepts_main_bundle_and_refuses_embedded_widget(self):
        self.assertEqual(self.check(widget=False, build="200106")["extensions"], [])
        with self.assertRaisesRegex(ValueError, "not part of this release"):
            self.check(build="200106")

    def test_foreign_or_renamed_extension_is_refused(self):
        with self.assertRaisesRegex(ValueError, "extension bundle ID"):
            self.check(identifier=MAIN + ".foreign")

    def test_extension_must_cover_the_main_apps_devices(self):
        with self.assertRaisesRegex(ValueError, "cover main app devices"):
            self.check(widget_devices=["different-fixture-device"])

    def test_extension_cannot_use_another_certificate(self):
        with self.assertRaisesRegex(ValueError, "extension certificate mismatch"):
            self.check(widget_certificate=b"different-fixture-certificate")

    def test_widget_cannot_inherit_main_app_privileges(self):
        with self.assertRaisesRegex(ValueError, "unexpected extension entitlement"):
            self.check(extra_entitlements={"aps-environment": "development"})

    def test_extension_version_must_match_main_app(self):
        with self.assertRaisesRegex(ValueError, "extension version mismatch"):
            self.check(widget_build="200103")


if __name__ == "__main__":
    unittest.main()
