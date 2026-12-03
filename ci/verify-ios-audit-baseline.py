"""Prove selected regressions with old behavior, then restore exact candidate bytes.

Runs only in the disposable simulator checkout when explicitly requested by CI.
The normal native suite must subsequently pass against the restored sources.
"""
from pathlib import Path
import hashlib
import json
import subprocess
import sys

audio = Path('v2/ios/App/Platform/CloudAudioController.swift')
runtime = Path('v2/ios/App/Platform/CloudRuntime.swift')
store = Path('v2/ios/App/CloudStore.swift')
recording = Path('v2/ios/App/Platform/CloudCallRecording.swift')
original = {p: p.read_bytes() for p in [audio, runtime, store, recording]}
expected = {
    'AudioSessionBoundaryTests/testOrdinaryCredentialRotationKeepsRecordingForTheSameCall()',
    'CallMuteBoundaryTests/testMutePersistsWithinOneCallButNeverLeaksIntoTheNextCall()',
    'PushRegistrationTests/testNewTokensArrivingDuringAnOlderRegistrationAreNotLost()',
    'PushRegistrationTests/testReplacementLoginRegistersLatestTokensWithItsOwnAccount()',
    'IncomingEventTests/testPreviouslyAcknowledgedIncomingEventResolvesWithoutDrainingBacklog()',
    'SessionBoundaryTests/testLateDialSubmissionCannotClearReplacementLoginCallOrRecording()',
    'RecordingFailureTests/testPCMWriteFailureStopsVisibleRecordingAndPreservesWrittenAudio()',
}
try:
    source = audio.read_text()
    assert source.count('desiredAuth?.identity != auth?.identity') == 1
    source = source.replace('desiredAuth?.identity != auth?.identity',
                            'desiredAuth?.session.sessionId != auth?.session.sessionId')
    assert source.count('        setMuted(false)\n') == 2
    source = source.replace('        setMuted(false)\n', '')
    audio.write_text(source)
    source = runtime.read_text()
    old = '''        registrationPending = true
        guard !registering else { return }'''
    assert source.count(old) == 1
    source = source.replace(old, '''        guard !registering else { return }
        registrationPending = true''')
    runtime.write_text(source)
    source = store.read_text()
    lookup = '        if let eventId { return await resolveIncomingEvent(eventId) }\n'
    assert source.count(lookup) == 1
    # Restore the old pending-only lookup: an already acknowledged incoming hint disappears.
    source = source.replace(lookup, '')
    ownership = '            guard self.outgoingID == id, self.credentials?.identity == auth.identity else { return false }\n'
    assert source.count(ownership) == 1
    store.write_text(source.replace(ownership, ''))
    source = recording.read_text()
    assert source.count('        if notify { onFailure() }') == 1
    recording.write_text(source.replace('        if notify { onFailure() }', '        if notify { _ = onFailure }'))
    help_text = subprocess.check_output(['xcodebuild', '-help'], stderr=subprocess.STDOUT)
    Path('build/audit-baseline-xcodebuild-help.txt').write_bytes(help_text)
    assert b'-collect-test-diagnostics' in help_text
    # These failures are intentional. Do not spend ten minutes collecting
    # a simulator sysdiagnose before the restored candidate can be tested.
    command = ['xcodebuild', '-collect-test-diagnostics', 'never', '-project', 'v2/ios/AirSIMCloudV2.xcodeproj', '-scheme', 'AirSIMCloudV2',
        '-destination', 'platform=iOS Simulator,id=' + sys.argv[1],
        '-derivedDataPath', 'build/ios-simulator', '-resultBundlePath', 'build/audit-baseline.xcresult']
    command += ['-only-testing:AirSIMCloudV2Tests/' + x.removesuffix('()') for x in sorted(expected)]
    command += ['CODE_SIGN_IDENTITY=-', 'test']
    with Path('build/audit-baseline.log').open('w') as log:
        result = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, timeout=600)
    summary = json.loads(subprocess.check_output(['xcrun', 'xcresulttool', 'get', 'test-results', 'summary',
        '--path', 'build/audit-baseline.xcresult']))
    Path('build/audit-baseline-summary.json').write_text(json.dumps(summary, indent=2))
    failures = {x['testIdentifierString'] for x in summary['testFailures']}
    assert result.returncode == 65, result.returncode
    assert failures == expected, failures
    assert summary['totalTestCount'] == len(expected) and summary['failedTests'] == len(expected) and summary['skippedTests'] == 0
    print(f'Reproduced all {len(expected)} expected native regressions with old behavior.')
finally:
    for path, content in original.items():
        path.write_bytes(content)
        assert path.read_bytes() == content
    Path('build/audit-baseline-restoration.json').write_text(json.dumps({
        'candidate_sources_restored': True,
        'sha256': {str(p): hashlib.sha256(raw).hexdigest() for p, raw in original.items()},
    }, indent=2))
