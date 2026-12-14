"""Verify an independently issued approval before any Apple signing operation."""
import base64
import json
import re
import time
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

DOMAIN=b"VOXORA-BUILD-APPROVAL-V1\n"
FIELDS={"schema","purpose","source_revision","build_identity","artifact_sha256","artifact_bytes","issued_at","expires_at","claims"}
def decode(value,limit):
    if not isinstance(value,str) or not re.fullmatch(r"[A-Za-z0-9_-]+",value) or len(value)>limit*2: raise ValueError("invalid build approval encoding")
    raw=base64.urlsafe_b64decode(value+"="*((4-len(value)%4)%4))
    if len(raw)>limit or base64.urlsafe_b64encode(raw).decode().rstrip("=")!=value: raise ValueError("invalid build approval encoding")
    return raw

def verify_approval(raw,public_key,purpose,digest,size,now=None):
    if len(raw)>65536: raise ValueError("build approval exceeds limit")
    envelope=json.loads(raw)
    if not isinstance(envelope,dict) or set(envelope)!={"payload","signature"}: raise ValueError("build approval is required")
    payload=decode(envelope["payload"],48000);signature=decode(envelope["signature"],64)
    key=serialization.load_pem_public_key(public_key)
    if not isinstance(key,Ed25519PublicKey) or len(signature)!=64: raise ValueError("independent approval key required")
    key.verify(signature,DOMAIN+payload)
    value=json.loads(payload)
    if not isinstance(value,dict) or set(value)!=FIELDS or json.dumps(value,ensure_ascii=False,separators=(",",":"),allow_nan=False).encode()!=payload:
        raise ValueError("invalid build approval schema")
    now=int(time.time()*1000) if now is None else now
    if type(value["schema"]) is not int or value["schema"]!=1 or value["purpose"]!=purpose or not isinstance(value["source_revision"],str) or not re.fullmatch(r"[a-f0-9]{40}",value["source_revision"]):
        raise ValueError("build approval purpose or revision mismatch")
    if not isinstance(value["build_identity"],str) or not re.fullmatch(r"[A-Za-z0-9._:/@+-]{1,240}",value["build_identity"]):raise ValueError("build identity is required")
    if value["artifact_sha256"]!=digest or not isinstance(digest,str) or not re.fullmatch(r"[a-f0-9]{64}",digest) or type(value["artifact_bytes"]) is not int or value["artifact_bytes"]!=size or not 0<size<=1073741824:
        raise ValueError("approved artifact mismatch")
    issued=value["issued_at"];expires=value["expires_at"]
    if type(issued) is not int or type(expires) is not int or issued<1 or issued>now+300000 or expires<=now or not 0<expires-issued<=7*86400000:
        raise ValueError("build approval expired or invalid")
    if not isinstance(value["claims"],dict):raise ValueError("approved claims are required")
    return value
