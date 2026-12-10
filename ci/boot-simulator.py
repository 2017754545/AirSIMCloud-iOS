"""Bound simulator startup to this job's disposable device."""
import subprocess,sys,json
from pathlib import Path

device=sys.argv[1]
identity=json.loads(Path('build/simulator-identity.json').read_text())
assert identity['udid']==device
subprocess.run(['xcrun','simctl','boot',device],timeout=45,check=False)
try:
    subprocess.run(['xcrun','simctl','bootstatus',device,'-b'],timeout=240,check=True)
except subprocess.TimeoutExpired:
    subprocess.run(['xcrun','simctl','list','devices','available'],timeout=30,check=False)
    raise SystemExit('The job-specific simulator did not boot within four minutes')
