"""Reject new legacy-brand text outside explicitly reviewed compatibility lines."""
from pathlib import Path
import json
import hashlib
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
assert sys.argv[1:] in ([], ["--ios"]), "Unsupported brand-check scope"
ios = bool(sys.argv[1:])
matrix = root / ("v2/ios/Brand/LegacyIdentifiers.json" if ios else "BRAND-COMPATIBILITY.json")
approved = json.loads(matrix.read_text(encoding="utf-8-sig"))
assert approved["purpose"] == "Reviewed compatibility identifiers, not display branding"
rules = {(item["path"], item["line_sha256"]) for item in approved["allowed_lines"]}
pattern = re.compile("airsim", re.I)
errors = []
files = subprocess.check_output(["git", "ls-files", "-z"], cwd=root).decode().split("\0")
skipped = {"SOURCE.json", "BRAND-COMPATIBILITY.json", "v2/ios/Brand/LegacyIdentifiers.json"}
history = approved["historical_files"]
for name in files:
    if not name or name in skipped:
        continue
    if name in history:
        assert hashlib.sha256((root / name).read_bytes().replace(b"\r\n", b"\n")).hexdigest() == history[name], "Historical evidence changed: " + name
        continue
    if ios and not (name.startswith(("v2/ios/", "ci/")) or name == ".github/workflows/ios-audit.yml"):
        continue
    if "/vendor/" in name and "/github.com/2017754545/" not in name:
        continue
    raw = (root / name).read_bytes()
    try:
        text = raw.decode("utf-8-sig")
    except UnicodeError:
        continue
    for number, line in enumerate(text.splitlines(), 1):
        if pattern.search(line) and (name, hashlib.sha256(line.encode()).hexdigest()) not in rules:
            errors.append(f"{name}:{number}")
if errors:
    raise SystemExit("Unreviewed legacy-brand occurrences: " + ", ".join(errors))
print("Legacy-brand text is limited to exact reviewed compatibility lines.")
