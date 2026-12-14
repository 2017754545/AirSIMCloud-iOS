"""Create a short-lived HTTPS manifest, landing page and QR for a verified internal IPA.

Usage: prepare-install.py IPA MACOS_REPORT REVISION EXTERNAL_KEY OUTPUT_DIRECTORY
Requires qrcode==8.2 and Pillow. All generated files remain outside the checkout.
"""
from datetime import datetime, timedelta, timezone
import base64
import hashlib
import hmac
import html
import json
import os
from pathlib import Path
import plistlib
import re
import secrets
import stat
import sys
import time
from urllib.parse import quote, urlencode
import qrcode

# Establish the boundary before any output is created, regardless of the
# caller's umask. This preparation host must enforce POSIX ownership/modes.
os.umask(0o077)

def private_directory(path):
    path.mkdir(parents=True, mode=0o700, exist_ok=True)
    for ancestor in path.absolute().parents:
        parent = ancestor.lstat()
        if not stat.S_ISDIR(parent.st_mode) or parent.st_uid not in (0, os.getuid()) or (parent.st_mode & 0o022 and not (parent.st_uid == 0 and parent.st_mode & stat.S_ISVTX)):
            raise ValueError("private output has an untrusted parent directory")
    info = path.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("private directory must be owner-owned, mode 0700 and not a symlink")

def private_key(path):
    private_directory(path.parent)
    directory = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        parent = os.fstat(directory)
        if parent.st_uid != os.getuid() or parent.st_mode & 0o077: raise ValueError("install key parent is not private")
        try:
            fd = os.open(path.name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=directory)
        except FileExistsError:
            fd = None
        if fd is not None:
            with os.fdopen(fd, "wb") as file:
                file.write(secrets.token_hex(32).encode("ascii")); file.flush(); os.fsync(file.fileno())
            os.fsync(directory)
        fd = os.open(path.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
        with os.fdopen(fd, "rb") as file:
            info = os.fstat(file.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077 or info.st_nlink != 1 or info.st_size > 128:
                raise ValueError("install key must be owner-owned, private, regular and have one link")
            return file.read(128).strip()
    finally:
        os.close(directory)


def package_digest(package):
    digest = hashlib.sha256()
    total = 0
    for chunk in iter(lambda: package.read(1024*1024), b""):
        total += len(chunk)
        if total > 1_073_741_824: raise ValueError("source package exceeds size limit")
        digest.update(chunk)
    return digest.hexdigest()


def main(source, report_path, revision, key_path, output):
    if os.name != "posix" or not hasattr(os, "O_NOFOLLOW"):
        raise ValueError("prepare installation on a POSIX host enforcing private ownership and no-follow opens")
    if not re.fullmatch(r"[0-9a-f]{7,40}", revision):
        raise ValueError("invalid source revision")
    if any((parent / ".git").exists() for target in [output, key_path] for parent in target.resolve().parents):
        raise ValueError("install output and key must stay outside the checkout")
    report = json.loads(report_path.read_text(encoding="utf-8"))
    fd = os.open(source, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as package:
        info = os.fstat(package.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o022 or info.st_nlink != 1 or not 0 < info.st_size <= 1_073_741_824:
            raise ValueError("source IPA must be a trusted regular file with one link")
        digest = package_digest(package)
        if report.get("signature_verified") is not True or report.get("sha256") != digest or report.get("bundle_id") != "com.starryxhs.airsim":
            raise ValueError("a matching macOS signature verification report is required")
        _publish(package, report, digest, revision, key_path, output)


def verified_copy(package, target, expected):
    temporary = target.with_name("private-" + secrets.token_hex(16) + ".part")
    try:
        package.seek(0)
        digest = hashlib.sha256()
        copied_bytes = 0
        with temporary.open("xb") as copied:
            for chunk in iter(lambda: package.read(1024*1024), b""):
                copied_bytes += len(chunk)
                if copied_bytes > 1_073_741_824: raise ValueError("source package exceeds size limit")
                digest.update(chunk); copied.write(chunk)
            copied.flush(); os.fsync(copied.fileno())
        if digest.hexdigest() != expected:
            raise ValueError("source package changed while staging")
        with temporary.open("rb") as copied:
            if package_digest(copied) != expected:
                raise ValueError("staged package digest mismatch")
        os.rename(temporary,target)
        directory = os.open(target.parent,os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try: os.fsync(directory)
        finally: os.close(directory)
    finally:
        temporary.unlink(missing_ok=True)


def _publish(package, report, digest, revision, key_path, output):
    key = private_key(key_path)
    if not re.fullmatch(rb"[0-9a-f]{64}", key):
        raise ValueError("invalid distribution key")
    expires = int(time.time()) + 72 * 3600
    base = "https://airsim.bg5ipl.top"
    def signed(name):
        path = f"/install-v2/{revision}/{name}"
        signature = hmac.new(key, f"airsim-v2-install-v1\n{expires}\n{path}".encode(), hashlib.sha256).hexdigest()
        return base + path + "?" + urlencode({"expires": expires, "sig": signature})
    destination = output / revision
    private_directory(output)
    destination.mkdir(mode=0o700, exist_ok=False)
    ipa_name = f"AirSIMCloudV2-{revision}-signed.ipa"
    verified_copy(package, destination / ipa_name, digest)
    ipa_url, manifest_url, page_url = signed(ipa_name), signed("manifest.plist"), signed("index.html")
    manifest = {"items": [{"assets": [{"kind": "software-package", "url": ipa_url}], "metadata": {
        "bundle-identifier": report["bundle_id"], "bundle-version": report["build"], "kind": "software", "title": "VOXORA"
    }}]}
    (destination / "manifest.plist").write_bytes(plistlib.dumps(manifest, sort_keys=False))
    expiry_text = datetime.fromtimestamp(expires, timezone(timedelta(hours=8))).strftime("%Y-%m-%d %H:%M（北京时间）")
    ota_url = "itms-services://?action=download-manifest&url=" + quote(manifest_url, safe="")
    icon_data = (Path(__file__).resolve().parents[1] / "Brand" / "AppIcon.png").read_bytes()
    icon = '<img alt="VOXORA" src="data:image/png;base64,' + base64.b64encode(icon_data).decode("ascii") + '">'
    document = f'''<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="referrer" content="no-referrer"><title>VOXORA · 内部测试安装</title><style>
    *{{box-sizing:border-box}}body{{margin:0;background:#f7f9ff;color:#101820;font:16px/1.6 -apple-system,BlinkMacSystemFont,sans-serif}}main{{max-width:460px;margin:44px auto;padding:24px}}img{{width:76px;height:76px;border-radius:18px}}h1{{font-size:28px;margin:20px 0 4px}}p{{color:#3c4a5d;margin:12px 0}}.meta{{font-size:13px;color:#6b7a8f}}a{{color:#007aa6}}.install{{display:block;margin:28px 0 16px;padding:13px 16px;background:#007aa6;border-radius:12px;color:white;text-align:center;text-decoration:none;font-weight:600}}.note{{background:white;border:1px solid #e6e9ed;border-radius:16px;padding:16px;margin-top:24px}}code{{font-size:11px;word-break:break-all}}footer{{font-size:12px;color:#6b7a8f;margin-top:28px}}</style></head><body><main>{icon}
    <h1>VOXORA</h1><div class="meta">iOS {html.escape(report['minimum_ios'])}+ · 内部测试 · {html.escape(report["version"])} ({html.escape(report["build"])})</div>
    <p>请用 Safari 打开本页，再点击安装。</p><a class="install" href="{html.escape(ota_url)}">在 iPhone 安装</a>
    <p class="meta"><a href="{html.escape(ipa_url)}">下载已签名 IPA</a></p>
    <div class="note"><p>签名与描述文件已通过系统校验。本包只适用于描述文件中登记的 iPhone（当前 {report['registered_device_count']} 台）。</p>
    <p>如系统提示，请按要求信任开发者或启用开发者模式。电话、短信、推送与双向声音仍需真机测试。</p></div>
    <footer>安装链接有效至 {expiry_text}<br>SHA-256<br><code>{digest}</code></footer></main></body></html>'''
    (destination / "index.html").write_text(document, encoding="utf-8")
    qr_path = output / f"AirSIMCloudV2-{revision}-install-qr.png"
    qr = qrcode.QRCode(error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=8, border=4)
    qr.add_data(page_url); qr.make(fit=True); qr.make_image(fill_color="black", back_color="white").save(qr_path)
    access = {"revision": revision, "sha256": digest, "expires_at": expires, "expires_at_local": expiry_text,
        "page_url": page_url, "manifest_url": manifest_url, "ipa_url": ipa_url, "qr_path": str(qr_path), "device_installation_verified": False}
    (output / f"install-access-{revision}.json").write_text(json.dumps(access, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"prepared": revision, "expires_at_local": expiry_text, "registered_devices": report['registered_device_count'], "qr_path": str(qr_path)}, ensure_ascii=False))


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3], Path(sys.argv[4]), Path(sys.argv[5]))
