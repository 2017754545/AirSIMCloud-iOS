"""Bound simulator startup to this job's disposable device."""
import subprocess,sys,json,os
from pathlib import Path

device=sys.argv[1]
identity=json.loads(Path('build/simulator-identity.json').read_text())
assert identity['udid']==device
assert identity.get('job_identity')==os.environ.get('GITHUB_RUN_ID','')+':'+os.environ.get('GITHUB_RUN_ATTEMPT','')

def bounded(command,timeout,check=False):
    try:
        return subprocess.run(command,timeout=timeout,check=check).returncode==0
    except (subprocess.TimeoutExpired,subprocess.CalledProcessError):
        return False

# Bring up the simulator frontend as well as its device service. A cold runner
# can otherwise acknowledge `boot` while bootstatus and subsequent simctl
# requests stall. Every operation remains confined to this attempt's UDID.
simulator=Path(os.environ.get('DEVELOPER_DIR','/Applications/Xcode.app/Contents/Developer'))/'Applications/Simulator.app'
for attempt in range(2):
    if attempt:
        print('Retrying startup of this attempt\'s simulator',flush=True)
        bounded(['xcrun','simctl','shutdown',device],30)
    if simulator.is_dir():
        bounded(['/usr/bin/open','-g','-a',str(simulator),'--args','-CurrentDeviceUDID',device],30)
    bounded(['xcrun','simctl','boot',device],45)
    if bounded(['xcrun','simctl','bootstatus',device,'-b'],300,True):
        break
else:
    bounded(['xcrun','simctl','list','devices','available'],15)
    bounded(['/bin/ps','-axo','pid,comm,%cpu,%mem'],15)
    bounded(['/bin/df','-h'],15)
    raise SystemExit('The job-specific simulator did not start after one bounded recovery attempt')
