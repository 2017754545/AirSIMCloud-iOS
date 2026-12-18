"""Sign a GitHub-built IPA using a local JSON configuration kept outside the repository.

Configuration keys: certificate, profile, password, zsign, approval_public_key.
Usage: sign-local.py IPA OUTPUT CONFIG INDEPENDENT_APPROVAL. Do not commit the config.
This tool never prints certificate material, profile contents, passwords or UDIDs.
"""
from datetime import datetime, timezone
import hashlib
import os
import stat
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import zipfile
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.serialization import pkcs12
from cryptography.exceptions import InvalidSignature
from build_approval import verify_approval

os.umask(0o077)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def bounded_file(path,limit,private=False,trusted=False):
    fd=os.open(path,os.O_RDONLY|getattr(os,"O_NOFOLLOW",0)|getattr(os,"O_NONBLOCK",0))
    with os.fdopen(fd,"rb") as file:
        info=os.fstat(file.fileno())
        require(stat.S_ISREG(info.st_mode) and 0<info.st_size<=limit,"invalid signing input file")
        if os.name=="posix" and (private or trusted):
            require(info.st_uid in ((os.getuid(),) if private else (0,os.getuid())) and info.st_nlink==1
                and not info.st_mode & (0o077 if private else 0o022),"untrusted signing input ownership")
        value=file.read(limit+1);require(len(value)<=limit,"signing input exceeds limit")
        return value


def sign(source, destination, config_path, approval_path=None):
    require(approval_path is not None, "independent build approval is required")
    require(not destination.exists() and source.is_file(), "invalid input or output already exists")
    require(not any((parent / ".git").exists() for parent in config_path.resolve().parents), "signing config must stay outside the checkout")
    require(not any((parent / ".git").exists() for parent in destination.resolve().parents), "signed packages must stay outside the checkout")
    if os.name=="posix":
        info=config_path.lstat()
        require(stat.S_ISREG(info.st_mode) and info.st_uid==os.getuid() and not info.st_mode & 0o077 and info.st_nlink==1,"signing config must be owner-only")
        for parent in [config_path.absolute().parent,*config_path.absolute().parent.parents]:
            info=parent.lstat()
            require(stat.S_ISDIR(info.st_mode) and info.st_uid in (0,os.getuid()) and
                (not info.st_mode & 0o022 or info.st_uid==0 and info.st_mode & stat.S_ISVTX),"untrusted signing parent directory")
    config = json.loads(bounded_file(config_path,65536,private=True).decode('utf-8-sig'))
    trust_path=Path(config["approval_public_key"])
    require(trust_path.is_absolute(),"approval trust path must be absolute")
    require(not any((parent / ".git").exists() for parent in trust_path.resolve().parents), "approval trust must stay outside the checkout")
    public_key=bounded_file(trust_path,4096,trusted=True)
    envelope=bounded_file(approval_path,65536)
    require(len(envelope)<=65536,"approval exceeds limit")
    destination.parent.mkdir(parents=True,mode=0o700,exist_ok=True)
    if os.name=="posix":
        info=destination.parent.lstat()
        require(stat.S_ISDIR(info.st_mode) and info.st_uid==os.getuid() and not info.st_mode & 0o077,"signed output parent must be private")
    with tempfile.TemporaryDirectory(prefix="ios-approved-",dir=config_path.parent) as directory:
        approved_source=Path(directory)/"approved.ipa"
        flags=os.O_RDONLY|getattr(os,"O_NOFOLLOW",0)|getattr(os,"O_NONBLOCK",0)
        fd=os.open(source,flags)
        with os.fdopen(fd,"rb") as original, approved_source.open("xb") as copied:
            metadata=os.fstat(original.fileno())
            require(stat.S_ISREG(metadata.st_mode) and metadata.st_nlink==1 and 0<metadata.st_size<=1073741824,"invalid source package")
            digest=hashlib.sha256();size=0
            for chunk in iter(lambda:original.read(1024*1024),b""):
                size+=len(chunk);require(size<=1073741824,"package exceeds limit")
                digest.update(chunk);copied.write(chunk)
            copied.flush();os.fsync(copied.fileno())
        approval=verify_approval(envelope,public_key,"ios-signing",digest.hexdigest(),size)
        return sign_verified(approved_source,destination,config_path,config,approval,json.loads(envelope),public_key)


def sign_verified(source, destination, config_path, config, approval, envelope, approval_key):
    profile_data = Path(config["profile"]).read_bytes()
    start, end = profile_data.index(b"<?xml"), profile_data.index(b"</plist>") + 8
    profile = plistlib.loads(profile_data[start:end])
    expected_id = "77NNLP7P42.com.starryxhs.airsim"
    require(profile["Entitlements"].get("application-identifier") == expected_id, "provisioning app ID mismatch")
    require(profile["ExpirationDate"].replace(tzinfo=timezone.utc) > datetime.now(timezone.utc), "profile expired")
    with zipfile.ZipFile(source) as archive:
        info_paths = [name for name in archive.namelist() if name.startswith("Payload/") and name.count("/") == 2 and name.endswith(".app/Info.plist")]
        require(len(info_paths) == 1, "expected one app")
        info = plistlib.loads(archive.read(info_paths[0]))
        require(info["CFBundleIdentifier"] == "com.starryxhs.airsim", "source app ID mismatch")
        # A main-App profile cannot provision embedded Widget extensions.
        # Keep the last verified installable build until each extension has a
        # separately validated profile and the multi-bundle signer is configured.
        require(not any(".appex/Info.plist" in name for name in archive.namelist()), "extension signing configuration is required")
    require(approval["claims"]=={"bundle_id":info["CFBundleIdentifier"],"build":info["CFBundleVersion"],"version":info["CFBundleShortVersionString"]},"approved app version differs")
    key, certificate, chain = pkcs12.load_key_and_certificates(Path(config["certificate"]).read_bytes(), config["password"].encode())
    require(key is not None and certificate is not None, "missing signing identity")
    require(certificate.not_valid_after_utc > datetime.now(timezone.utc), "certificate expired")
    require(certificate.public_bytes(serialization.Encoding.DER) in profile["DeveloperCertificates"], "certificate/profile mismatch")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="ios-sign-", dir=config_path.parent) as directory:
        private_pem = Path(directory) / "identity.pem"
        certificate_pem = Path(directory) / "certificate.pem"
        entitlements_file = Path(directory) / "entitlements.plist"
        requested = plistlib.loads((Path(__file__).resolve().parents[1] / "Config" / "VoxoraCloud.entitlements").read_bytes())
        allowed = profile["Entitlements"]
        for name, value in requested.items():
            permission = allowed.get(name)
            require(permission == "*" or permission == value or (
                isinstance(value, list) and isinstance(permission, list) and ("*" in permission or all(x in permission for x in value))
            ), "requested entitlement is absent from provisioning profile")
        requested.update({"application-identifier": expected_id, "com.apple.developer.team-identifier": "77NNLP7P42",
            "get-task-allow": allowed.get("get-task-allow", False), "keychain-access-groups": [expected_id]})
        entitlements_file.write_bytes(plistlib.dumps(requested))
        # The owner-only temporary directory and umask protect the short-lived
        # PEM. No PKCS#12 password is exposed in the process argument list.
        private_pem.write_bytes(key.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,serialization.NoEncryption()))
        certificate_pem.write_bytes(certificate.public_bytes(serialization.Encoding.PEM)
            + b"".join(item.public_bytes(serialization.Encoding.PEM) for item in chain or []))
        result = subprocess.run([config["zsign"], "-q", "-f", "-k", str(private_pem), "-c", str(certificate_pem),
            "-m", config["profile"], "-e", str(entitlements_file), "-z", "9", "-o", str(destination), str(source)],
            capture_output=True, timeout=120, check=False)
        require(result.returncode == 0 and destination.is_file(), "local signing failed")
    with zipfile.ZipFile(destination) as archive:
        signed_info = plistlib.loads(archive.read(info_paths[0]))
        require(signed_info["CFBundleIdentifier"] == info["CFBundleIdentifier"], "signer changed bundle ID")
        app_path = info_paths[0].removesuffix("Info.plist")
        require(archive.read(app_path + "embedded.mobileprovision") == profile_data, "signed profile mismatch")
        require(app_path + "_CodeSignature/CodeResources" in archive.namelist(), "signature resources missing")
        require(not any(name.lower().endswith((".p12", ".p8", ".pem", ".key")) for name in archive.namelist()), "private material in package")
    report = {
        "source_sha256": approval["artifact_sha256"],
        "source_revision": approval["source_revision"], "build_identity": approval["build_identity"],
        "build_approval": envelope,
        "approval_key_sha256": hashlib.sha256(serialization.load_pem_public_key(approval_key).public_bytes(serialization.Encoding.DER,serialization.PublicFormat.SubjectPublicKeyInfo)).hexdigest(),
        "sha256": hashlib.sha256(destination.read_bytes()).hexdigest(),
        "bundle_id": signed_info["CFBundleIdentifier"], "registered_device_count": len(profile.get("ProvisionedDevices", [])),
        "profile_expires_at": profile["ExpirationDate"].isoformat() + "Z",
        "macos_signature_verified": False, "installation_on_test_device_verified": False,
    }
    destination.with_suffix(".json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False))


if __name__ == "__main__":
    try:
        require(len(sys.argv)==5,"usage: sign-local.py IPA OUTPUT CONFIG INDEPENDENT_APPROVAL")
        sign(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]))
    except (OSError, ValueError, KeyError, IndexError, zipfile.BadZipFile, subprocess.TimeoutExpired, InvalidSignature) as error:
        print("Local signing failed: " + type(error).__name__, file=sys.stderr)
        sys.exit(1)
