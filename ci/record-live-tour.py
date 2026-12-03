from pathlib import Path
import subprocess,os,json,time,signal
model=os.environ.get('AIRSIM_SIMULATOR_MODEL','iPhone 16 Pro Max')
devices=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','available','-j']))['devices']
device=next(d for version,values in devices.items() if 'iOS-' in version for d in values if d['name']==model)
device_id=device['udid']
out=Path('build/live-tour');out.mkdir(parents=True,exist_ok=True)
subprocess.run(['xcrun','simctl','status_bar',device_id,'override','--time','9:41','--dataNetwork','wifi','--batteryState','charged','--batteryLevel','100'],check=True)
subprocess.run(['xcrun','simctl','ui',device_id,'appearance','light'],check=True)
raw=out/'ios-actual-taps-raw.mp4'
log=(out/'recorder.log').open('w')
started=time.time()
record=subprocess.Popen(['xcrun','simctl','io',device_id,'recordVideo','--codec=h264',str(raw)],stdout=log,stderr=subprocess.STDOUT)
time.sleep(1)
if record.poll() is not None:raise RuntimeError('Simulator screen recorder exited before the tour')
command=['xcodebuild','-project','v2/ios/AirSIMCloudV2.xcodeproj','-scheme','AirSIMCloudV2','-destination','platform=iOS Simulator,id='+device_id,'-derivedDataPath','build/ios-live','-resultBundlePath','build/LiveTour.xcresult','-only-testing:AirSIMCloudV2UITests/LiveTourTests/testActualTapTour','CODE_SIGN_IDENTITY=-','test']
try:
    with (out/'ios-tour.log').open('w') as f:
        result=subprocess.run(command,stdout=f,stderr=subprocess.STDOUT)
finally:
    record.send_signal(signal.SIGINT)
    record.wait(timeout=30)
    log.close()
(out/'recording.json').write_text(json.dumps({'started_at':started,'finished_at':time.time(),'device':model,'device_id':device_id,'test_exit_code':result.returncode,'native_recording':True,'redacted_demo_data':True},indent=2))
if raw.stat().st_size<1024:raise RuntimeError('The screen recording is empty')
subprocess.run(['xcrun','xcresulttool','get','test-results','summary','--path','build/LiveTour.xcresult'],stdout=(out/'tests-summary.json').open('w'),check=True)
raise SystemExit(result.returncode)
