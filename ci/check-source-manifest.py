"""Check the committed source inventory. This is not release or audit approval."""
from pathlib import Path
import hashlib
import json
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
manifest = root / "SOURCE.json"
paths = [name for name in subprocess.check_output(["git", "ls-files", "-z"], cwd=root).decode().split("\0")
         if name and name != "SOURCE.json"]

def inventory():
    # Git content is canonical across Windows/Linux checkout newline settings.
    return {name: hashlib.sha256(subprocess.check_output(["git", "show", ":" + name], cwd=root)).hexdigest()
            for name in sorted(paths)}

if sys.argv[1:] == ["--write"]:
    value = {
        "schema": 2,
        "source_kind": "git_source_inventory",
        "hash_basis": "Git index blobs, excluding this self-referential manifest",
        "release_status": "unreleased_candidate",
        "revision_binding": "Obtain the actual commit from Git or the separately signed build approval",
        "base_revision": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root).decode().strip(),
        "candidate_versions": {"ios": "2.0.13 (200170)", "android": "2.0.13 (200043)", "cloud": "2.0.20 (200050)", "linux": "2.0.15 (200035)"},
        "historical_snapshot": "docs/history/source-200159.json",
        "note": "An inventory is not evidence of manual review, compilation, signing, upload, deployment or device acceptance.",
        "file_sha256": inventory(),
    }
    manifest.write_bytes((json.dumps(value, ensure_ascii=False, indent=2) + "\n").encode())
    print("Generated exact source inventory; no release claims created.")
elif not sys.argv[1:]:
    value = json.loads(manifest.read_text(encoding="utf-8-sig"))
    actual = inventory()
    assert value.get("file_sha256") == actual, "Source inventory differs from the Git files being checked"
    # CI build mirrors bind their own restricted export to a private commit.
    # The root private inventory deliberately carries no published booleans.
    if value.get("source_kind") == "git_source_inventory":
        assert value["release_status"] == "unreleased_candidate"
        assert not any(key in value for key in ["production_deployed", "component_validation", "source_revision"])
    print(f"Verified {len(actual)} exact source blobs; release approval remains separate.")
else:
    raise SystemExit("Use no arguments to check or --write to inventory staged source")
