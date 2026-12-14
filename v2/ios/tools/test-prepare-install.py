"""POSIX-only permission regression tests, using synthetic packages and QR output."""
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import runpy
import stat
import sys
import tempfile
import types
import unittest
from unittest.mock import patch

class QR:
    def __init__(self, **kwargs): pass
    def add_data(self, value): pass
    def make(self, **kwargs): pass
    def make_image(self, **kwargs): return self
    def save(self, path): Path(path).write_bytes(b"synthetic QR artifact")

with patch.dict(sys.modules, {"qrcode": types.SimpleNamespace(QRCode=QR, constants=types.SimpleNamespace(ERROR_CORRECT_M=0))}):
    tool = runpy.run_path(str(Path(__file__).with_name("prepare-install.py")))

@unittest.skipUnless(os.name == "posix", "requires POSIX ownership and modes")
class InstallPrivacy(unittest.TestCase):
    # macOS exposes its temporary root through /var -> /private/var. Use
    # the real trusted fixture root; production must still reject symlinks.
    def test_verified_copy_matches_the_open_package_and_is_private(self):
        with tempfile.TemporaryDirectory() as tmp:
            target=Path(tmp).resolve(strict=True)/"copy.ipa"; data=b"ordinary verified package"
            tool["verified_copy"](io.BytesIO(data),target,hashlib.sha256(data).hexdigest())
            self.assertEqual(target.read_bytes(),data)
            self.assertEqual(stat.S_IMODE(target.stat().st_mode),0o600)

    def test_incomplete_copy_does_not_publish_a_package(self):
        with tempfile.TemporaryDirectory() as tmp:
            target=Path(tmp).resolve(strict=True)/"copy.ipa"
            with self.assertRaises(ValueError):
                tool["verified_copy"](io.BytesIO(b"incomplete"),target,hashlib.sha256(b"complete package").hexdigest())
            self.assertFalse(target.exists())
            self.assertEqual(list(Path(tmp).resolve(strict=True).iterdir()),[])

    def test_artifacts_are_private_even_when_invoked_with_umask_022(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp).resolve(strict=True); package=root/"synthetic.ipa"; package.write_bytes(b"synthetic package")
            report=root/"report.json"; report.write_text(json.dumps(dict(signature_verified=True,
                sha256=hashlib.sha256(package.read_bytes()).hexdigest(),bundle_id="com.starryxhs.airsim",
                build="200156",version="2.0.0",minimum_ios="18.0",registered_device_count=1)))
            output=root/"output"; key=root/"private"/"install.key"
            # Simulate process invocation under a permissive parent shell.
            old=os.umask(0o022)
            try:
                with patch.dict(sys.modules, {"qrcode": types.SimpleNamespace(QRCode=QR, constants=types.SimpleNamespace(ERROR_CORRECT_M=0))}):
                    loaded=runpy.run_path(str(Path(__file__).with_name("prepare-install.py")))
                with contextlib.redirect_stdout(io.StringIO()): loaded["main"](package,report,"a"*40,key,output)
            finally: os.umask(old)
            for path in [key.parent,output,*output.rglob("*")]:
                self.assertEqual(stat.S_IMODE(path.stat().st_mode),0o700 if path.is_dir() else 0o600,str(path))
            self.assertEqual(stat.S_IMODE(key.stat().st_mode),0o600)

    def test_world_readable_symlinked_or_hardlinked_keys_are_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp).resolve(strict=True); parent=root/"private"; parent.mkdir(mode=0o700)
            key=parent/"install.key"; key.write_text("a"*64); key.chmod(0o644)
            with self.assertRaises(ValueError): tool["private_key"](key)
            key.chmod(0o600); link=parent/"link.key"; link.symlink_to(key)
            with self.assertRaises(OSError): tool["private_key"](link)
            hard=parent/"hard.key"; os.link(key,hard)
            with self.assertRaises(ValueError): tool["private_key"](hard)
            self.assertEqual(key.read_text(),"a"*64)

    def test_symlinked_ancestor_is_rejected_even_with_a_private_leaf(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp).resolve(strict=True)
            target=root/"target"; target.mkdir(mode=0o700)
            leaf=target/"private"; leaf.mkdir(mode=0o700)
            alias=root/"alias"; alias.symlink_to(target,target_is_directory=True)
            with self.assertRaises(ValueError): tool["private_directory"](alias/"private")

    def test_shared_or_symlinked_output_directories_are_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp).resolve(strict=True); shared=root/"shared"; shared.mkdir(mode=0o755); shared.chmod(0o755)
            with self.assertRaises(ValueError): tool["private_directory"](shared)
            target=root/"target"; target.mkdir(mode=0o700); link=root/"link"; link.symlink_to(target,target_is_directory=True)
            with self.assertRaises(ValueError): tool["private_directory"](link)

if __name__ == "__main__": unittest.main()
