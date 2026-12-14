"""Issue an offline iOS signing approval only for pinned, successful GitHub CI.

Usage: approve-ci-build.py TRUST_CONFIG RUN_ID ARTIFACT_ZIP IPA APPROVAL_OUTPUT
Trust configuration and its separate Ed25519 issuer key must stay outside Git.
The signer never accepts a key or an approval selected by CI artifact contents.
"""
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import sys
import time
import urllib.request
import zipfile
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from build_approval import DOMAIN

REPOSITORY="2017754545/Voxora-iOS"
REPOSITORY_ID=1481158044
WORKFLOW=".github/workflows/ios-audit.yml"

def require(value,message):
    if not value: raise ValueError(message)

def read_file(path,limit,private=False):
    fd=os.open(path,os.O_RDONLY|getattr(os,"O_NOFOLLOW",0)|getattr(os,"O_NONBLOCK",0))
    with os.fdopen(fd,"rb") as source:
        info=os.fstat(source.fileno())
        require(stat.S_ISREG(info.st_mode) and info.st_nlink==1 and 0<info.st_size<=limit,"invalid approval input")
        if private and os.name=="posix":require(info.st_uid==os.getuid() and not info.st_mode&0o077,"approval input must be owner-only")
        raw=source.read(limit+1);require(len(raw)<=limit,"approval input exceeds limit");return raw

def external(path):
    path=Path(path).absolute()
    require(not path.is_symlink() and not any((parent/".git").exists() for parent in path.resolve().parents),"approval trust must stay outside Git")
    return path

def api(path,token):
    require(path.startswith("/") and not path.startswith("//"),"invalid GitHub evidence path")
    headers={"Accept":"application/vnd.github+json","User-Agent":"VOXORA-offline-release-approval"}
    if token:headers["Authorization"]="Bearer "+token
    url="https://api.github.com/repos/"+REPOSITORY+path
    with urllib.request.urlopen(urllib.request.Request(url,headers=headers),timeout=45) as response:
        require(response.geturl()==url and response.status==200,"unexpected GitHub evidence response")
        data=response.read(4*1024*1024+1);require(len(data)<=4*1024*1024,"GitHub evidence exceeds limit")
        return json.loads(data)

def verify_evidence(config,run,artifact,archive,ipa,manifest,workflow):
    require(run.get("status")=="completed" and run.get("conclusion")=="success" and run.get("event")=="workflow_dispatch","CI has not passed")
    require(run.get("head_sha")==config["public_commit"] and run.get("head_branch")==config["branch"]
        and run.get("path")==WORKFLOW and run.get("repository",{}).get("full_name")==REPOSITORY
        and run.get("repository",{}).get("id")==REPOSITORY_ID,"CI identity differs from approved source")
    require(hashlib.sha256(workflow).hexdigest()==config["workflow_sha256"],"CI workflow is not trusted")
    require(artifact.get("name")==("Voxora-iOS-27-audit" if config.get("bundle_id")=="com.voxora.ios" else "AirSIM-iOS-27-audit") and not artifact.get("expired")
        and artifact.get("workflow_run",{}).get("id")==run["id"],"CI artifact identity is invalid")
    require(artifact.get("digest")=="sha256:"+hashlib.sha256(archive).hexdigest(),"CI archive digest mismatch")
    require(manifest.get("source_revision")==config["source_revision"] and str(manifest.get("build"))==str(config["build"]),"CI source manifest differs")
    require(manifest.get("file_sha256")==config["source_sha256"],"CI component source hashes differ")
    with zipfile.ZipFile(io.BytesIO(archive)) as z:
        require(len(z.infolist())<20000 and sum(x.file_size for x in z.infolist())<=1073741824,"CI archive exceeds limits")
        def entry(name,limit):
            require(z.namelist().count(name)==1,"missing or duplicate CI evidence")
            require(z.getinfo(name).file_size<=limit,"CI evidence exceeds limit")
            return z.read(name)
        info=json.loads(entry("build/build-info.json",65536))
        tests=json.loads(entry("build/tests-summary.json",4*1024*1024))
        require(info.get("public_commit")==config["public_commit"] and info.get("source_revision")==config["source_revision"]
            and str(info.get("build"))==str(config["build"]) and info.get("validation_scope")==config.get("validation_scope","security") and config.get("validation_scope","security") in {"security","security-login"} and info.get("signed") is False,"CI build identity differs")
        require(tests.get("result")=="Passed" and tests.get("failedTests")==tests.get("skippedTests")==0
            and tests.get("passedTests",0)>=config["minimum_tests"] and not tests.get("runtimeWarnings")
            and not tests.get("testFailures"),"native tests did not pass")
        devices=tests.get("devicesAndConfigurations",[])
        require(len(devices)==1 and devices[0].get("device",{}).get("deviceName")=="iPhone 16 Pro Max"
            and int(devices[0]["device"]["osVersion"].split(".")[0])>=27,"required simulator was not tested")
        original=entry("build/"+("Voxora" if config.get("bundle_id")=="com.voxora.ios" else "AirSIMCloudV2")+"-BUILD-ONLY-unsigned.ipa",256*1024*1024)
        require(hashlib.sha256(original).digest()==hashlib.sha256(ipa).digest(),"signing input differs from the original CI artifact")
    with zipfile.ZipFile(io.BytesIO(ipa)) as z:
        names=[n for n in z.namelist() if n.startswith("Payload/") and n.count("/")==2 and n.endswith(".app/Info.plist")]
        require(len(names)==1 and not any(n.endswith("embedded.mobileprovision") for n in z.namelist()),"unsigned app structure differs")
        info=plistlib.loads(z.read(names[0]))
        bundle_id=config.get("bundle_id","com.starryxhs.airsim")
        require(bundle_id in {"com.starryxhs.airsim","com.voxora.ios"},"unsupported approved app identity")
        require(info.get("CFBundleIdentifier")==bundle_id and str(info.get("CFBundleVersion"))==str(config["build"]),"compiled app identity differs")
        extension_paths=[n for n in z.namelist() if n.endswith(".appex/Info.plist")]
        expected_extensions={"com.voxora.ios.widgets":"com.apple.widgetkit-extension",
            "com.voxora.ios.notifications":"com.apple.usernotifications.service"} if bundle_id=="com.voxora.ios" else {}
        require(len(extension_paths)==len(expected_extensions),"unsigned extension count differs")
        seen=set()
        for path in extension_paths:
            require(path.startswith(names[0].removesuffix("Info.plist")+"PlugIns/") and path.count("/")==4,"unexpected nested extension")
            extension=plistlib.loads(z.read(path));identifier=extension.get("CFBundleIdentifier")
            require(identifier in expected_extensions and identifier not in seen,"unsigned extension identity differs")
            require(extension.get("NSExtension",{}).get("NSExtensionPointIdentifier")==expected_extensions[identifier],"unsigned extension type differs")
            require(extension.get("CFBundleVersion")==info["CFBundleVersion"] and extension.get("CFBundleShortVersionString")==info["CFBundleShortVersionString"],"unsigned extension version differs")
            seen.add(identifier)
        return {"bundle_id":info["CFBundleIdentifier"],"build":str(info["CFBundleVersion"]),"version":info["CFBundleShortVersionString"]}

def issue(config_path,run_id,archive_path,ipa_path,output):
    config=json.loads(read_file(external(config_path),131072,private=True))
    require(re.fullmatch(r"[a-f0-9]{40}",config["public_commit"]) and re.fullmatch(r"[a-f0-9]{40}",config["source_revision"]),"approved revisions are invalid")
    token=read_file(external(config["github_token_file"]),4096,private=True).decode("utf-8-sig").strip() if config.get("github_token_file") else None
    run=api("/actions/runs/"+str(int(run_id)),token)
    artifacts=api("/actions/runs/"+str(int(run_id))+"/artifacts?per_page=100",token)
    matches=[a for a in artifacts["artifacts"] if a["name"]==("Voxora-iOS-27-audit" if config.get("bundle_id")=="com.voxora.ios" else "AirSIM-iOS-27-audit")]
    require(len(matches)==1,"expected one original CI artifact")
    artifact=api("/actions/artifacts/"+str(matches[0]["id"]),token)
    manifest=api("/contents/SOURCE.json?ref="+config["public_commit"],token)
    workflow=api("/contents/"+WORKFLOW+"?ref="+config["public_commit"],token)
    archive=read_file(archive_path,512*1024*1024);ipa=read_file(ipa_path,256*1024*1024)
    claims=verify_evidence(config,run,artifact,archive,ipa,json.loads(base64.b64decode(manifest["content"])),base64.b64decode(workflow["content"]))
    # Load the issuer key only after the live GitHub evidence and original
    # artifact have passed. This key is distinct from Apple/catalog keys.
    key=serialization.load_pem_private_key(read_file(external(config["issuer_private_key"]),4096,private=True),password=None)
    require(isinstance(key,Ed25519PrivateKey),"separate Ed25519 approval issuer required")
    public=key.public_key().public_bytes(serialization.Encoding.PEM,serialization.PublicFormat.SubjectPublicKeyInfo)
    require(public==read_file(external(config["issuer_public_key"]),4096),"issuer trust pin differs")
    now=int(time.time()*1000)
    value=dict(schema=1,purpose="ios-signing",source_revision=config["source_revision"],
        build_identity=f"github:{REPOSITORY}/actions/runs/{run_id}@{config['public_commit']}",
        artifact_sha256=hashlib.sha256(ipa).hexdigest(),artifact_bytes=len(ipa),issued_at=now,expires_at=now+86400000,claims=claims)
    payload=json.dumps(value,ensure_ascii=False,separators=(",",":"),allow_nan=False).encode()
    enc=lambda b:base64.urlsafe_b64encode(b).decode().rstrip("=")
    envelope=json.dumps(dict(payload=enc(payload),signature=enc(key.sign(DOMAIN+payload))))+"\n"
    fd=os.open(output,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    with os.fdopen(fd,"w",encoding="utf-8") as target:target.write(envelope);target.flush();os.fsync(target.fileno())
    print(json.dumps(dict(approved=True,build=config["build"],run_id=int(run_id),artifact_sha256=value["artifact_sha256"])))

if __name__=="__main__":
    if len(sys.argv)!=6:raise SystemExit(__doc__)
    issue(sys.argv[1],int(sys.argv[2]),sys.argv[3],sys.argv[4],sys.argv[5])
