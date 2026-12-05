from pathlib import Path
import json, subprocess, time, signal

out = Path('build/demo'); out.mkdir(parents=True, exist_ok=True)
identity = json.loads(Path('build/simulator-identity.json').read_text())
device = identity['udid']
subprocess.run(['xcrun','simctl','boot',device], check=False)
subprocess.run(['xcrun','simctl','bootstatus',device,'-b'], check=True)
subprocess.run(['xcrun','simctl','status_bar',device,'override','--time','9:41','--dataNetwork','wifi','--batteryState','charged','--batteryLevel','100'],check=True)
subprocess.run(['xcrun','simctl','ui',device,'appearance','light'],check=True)
base=['xcodebuild','-project','v2/ios/AirSIMCloudV2.xcodeproj','-scheme','AirSIMCloudV2','-destination','platform=iOS Simulator,id='+device,'-derivedDataPath','build/demo-derived','-parallel-testing-enabled','NO','CODE_SIGN_IDENTITY=-','CODE_SIGNING_ALLOWED=NO']
with (out/'build.log').open('w') as f:
    subprocess.run(base+['build-for-testing'],stdout=f,stderr=subprocess.STDOUT,check=True)
log=(out/'recorder.log').open('w')
started=time.time()
recorder=subprocess.Popen(['xcrun','simctl','io',device,'recordVideo','--codec=h264',str(out/'native-ui-raw.mp4')],stdout=log,stderr=subprocess.STDOUT)
time.sleep(1)
assert recorder.poll() is None
result=None
try:
    with (out/'tour.log').open('w') as f:
        result=subprocess.run(base+['test-without-building','-resultBundlePath','build/Demo.xcresult','-only-testing:AirSIMCloudV2UITests/LiveTourTests/testActualTapTour'],stdout=f,stderr=subprocess.STDOUT,timeout=720)
finally:
    recorder.send_signal(signal.SIGINT);recorder.wait(timeout=30);log.close()
    (out/'recording.json').write_text(json.dumps({'started_at':started,'finished_at':time.time(),'test_exit_code':None if result is None else result.returncode,'identity':identity,'native_recording':True,'demo_only':True,'about_removed':True},indent=2))
subprocess.run(['xcrun','xcresulttool','get','test-results','summary','--path','build/Demo.xcresult'],stdout=(out/'tests-summary.json').open('w'),check=True)
raise SystemExit(result.returncode)
