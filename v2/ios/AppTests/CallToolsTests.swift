import XCTest
import AVFAudio
@testable import AirSIMCloudV2

final class CallToolsTests: XCTestCase {
    func testPCMConversionClipsBeforeIntegerConversionAndRejectsNonFiniteSamples() {
        for sample in [Float.nan, .infinity, -.infinity] { XCTAssertEqual(PCMCollector.pcm16(sample), 0) }
        for sample in [Float.greatestFiniteMagnitude, 100, 1] { XCTAssertEqual(PCMCollector.pcm16(sample), 32767) }
        for sample in [-Float.greatestFiniteMagnitude, -100, -1] { XCTAssertEqual(PCMCollector.pcm16(sample), -32768) }
        XCTAssertEqual(PCMCollector.pcm16(0.5), 16384)
        XCTAssertEqual(PCMCollector.pcm16(-0.5), -16384)
    }
    func testEachHardwareClockMustAdvanceEvenWhenTheOtherDirectionWorks() {
        var input = CallIOProgress(now: 10)
        XCTAssertFalse(input.stalled(now: 11, capture: true, received: true, captured: 0, rendered: 160))
        XCTAssertTrue(input.stalled(now: 12, capture: true, received: true, captured: 0, rendered: 320))
        var output = CallIOProgress(now: 10)
        XCTAssertFalse(output.stalled(now: 11, capture: true, received: true, captured: 160, rendered: 0))
        XCTAssertTrue(output.stalled(now: 12, capture: true, received: true, captured: 320, rendered: 0))
        var early = CallIOProgress(now: 10)
        XCTAssertFalse(early.stalled(now: 30, capture: false, received: false, captured: 0, rendered: 0))
        XCTAssertFalse(early.stalled(now: 31, capture: false, received: true, captured: 0, rendered: 160))
    }
    func testProximityOnlyUsesActiveCallReceiverAndReleasesForOtherRoutes() {
        for state in ["incoming", "dialing", "connecting", "active"] {
            XCTAssertTrue(CallProximityPolicy.shouldMonitor(callState: state, audioActive: true, ports: [.builtInReceiver]))
            XCTAssertFalse(CallProximityPolicy.shouldMonitor(callState: state, audioActive: false, ports: [.builtInReceiver]))
            for port in [AVAudioSession.Port.builtInSpeaker, .bluetoothHFP, .bluetoothA2DP, .headphones, .airPlay] {
                XCTAssertFalse(CallProximityPolicy.shouldMonitor(callState: state, audioActive: true, ports: [port]))
            }
        }
        for state in ["ended", "ending", "held", "preparing"] {
            XCTAssertFalse(CallProximityPolicy.shouldMonitor(callState: state, audioActive: true, ports: [.builtInReceiver]))
        }
        XCTAssertFalse(CallProximityPolicy.shouldMonitor(callState: nil, audioActive: true, ports: [.builtInReceiver]))
        XCTAssertFalse(CallProximityPolicy.shouldMonitor(callState: "active", audioActive: true, ports: []))
    }
    func testHardwareRateMicrophoneBuffersProduceNonzeroWireFrames() async throws {
        for rate in [44_100.0, 48_000.0] {
            let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false))
            let count = AVAudioFrameCount(rate / 10)
            let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
            input.frameLength = count
            let channel = try XCTUnwrap(input.floatChannelData?[0])
            for i in 0..<Int(count) { channel[i] = 0.25 * sin(Float(i) * 2 * .pi * 440 / Float(rate)) }
            let (stream, continuation) = AsyncStream<Data>.makeStream()
            let collector = try PCMCollector(input: format, continuation: continuation)
            collector.consume(input); collector.close()
            var frames: [Data] = []
            for await frame in stream { frames.append(frame) }
            XCTAssertGreaterThanOrEqual(frames.count, 3, "A 100ms hardware buffer must yield 20ms wire frames")
            XCTAssertTrue(frames.allSatisfy { $0.count == 320 })
            XCTAssertTrue(frames.joined().contains { $0 != 0 }, "Do not substitute silence for microphone samples")
        }
    }
    @MainActor func testPendingCallAppearsBeforePermissionAndCanBeCancelledWithoutDialing() async throws {
        let store = CloudStore(loadSession: false)
        let now = Date().timeIntervalSince1970 * 1000
        store.sessionCoordinator.usePreview(.init(accessToken: "fixture", session: .init(sessionId: "s", accountId: "a", principalId: "p", deviceId: "d", absoluteExpiresAt: now + 60_000)))
        let line = LineDTO(lineId: "sim-2", slotIndex: 1, displayLabel: "SIM2", carrierLabel: "", displayNumber: "", callCapable: true, smsCapable: false)
        let gateway = GatewayDTO(gatewayId: "gateway", kind: "android", online: true, capabilities: ["call"], lines: [line])
        store.gateways = [gateway]
        store.selectedCallLine = .init(gateway: gateway, line: line)
        var permissionReply: CheckedContinuation<Bool, Never>?
        store.requestMicrophonePermission = { await withCheckedContinuation { permissionReply = $0 } }
        let task = Task { await store.dial(peer: "12345") }
        for _ in 0..<50 { if store.pendingDial != nil { break }; try await Task.sleep(for: .milliseconds(10)) }
        let pending = try XCTUnwrap(store.pendingDial)
        XCTAssertEqual(pending.peer, "12345"); XCTAssertEqual(pending.route.line.id, "sim-2")
        XCTAssertNil(store.presentedCall); XCTAssertTrue(store.calls.isEmpty)
        await store.dial(peer: "54321")
        XCTAssertEqual(store.pendingDial?.id, pending.id)
        store.cancelPendingDial()
        try XCTUnwrap(permissionReply).resume(returning: true); await task.value
        XCTAssertNil(store.pendingDial); XCTAssertTrue(store.calls.isEmpty)
        XCTAssertFalse(store.audio.running)
    }
    func testPreAnswerAudioNeverCapturesMicrophone() throws {
        for state in ["dialing", "connecting"] {
            let phase = try XCTUnwrap(CallAudioPhase(callState: state))
            XCTAssertEqual(phase, .early)
            XCTAssertFalse(phase.capturesMicrophone)
            XCTAssertFalse(phase.usesSyntheticUplinkClock(microphoneAvailable: false))
        }
        XCTAssertTrue(try XCTUnwrap(CallAudioPhase(callState: "active")).capturesMicrophone)
        XCTAssertTrue(try XCTUnwrap(CallAudioPhase(callState: "active")).usesSyntheticUplinkClock(microphoneAvailable: false))
        for state in ["incoming", "held", "ended", "ending"] { XCTAssertNil(CallAudioPhase(callState: state)) }
    }
    func testQualityUsesArrivalTimesAndDetectsStalledAudio() {
        var metrics = CallQualityMetrics()
        XCTAssertTrue(metrics.stale(at: 1))
        metrics.receive(at: 1, played: true)
        metrics.receive(at: 1.02, played: false)
        metrics.sent()
        XCTAssertEqual(metrics.receivedFrames, 2)
        XCTAssertEqual(metrics.sentFrames, 1)
        XCTAssertEqual(metrics.playbackDrops, 1)
        XCTAssertEqual(metrics.jitterMilliseconds, 0, accuracy: 0.001)
        XCTAssertFalse(metrics.stale(at: 2))
        XCTAssertTrue(metrics.stale(at: 3.1))
        metrics.receive(at: 1.06, played: true)
        XCTAssertGreaterThan(metrics.jitterMilliseconds, 0)
    }
    func testSocketBatchDecodesExactCallIdentity() throws {
        let raw = #"{"v":2,"type":"events.batch","body":{"events":[{"event_id":"evt-1","gateway_id":"gateway-a","event":"call.active","sequence":4,"payload":{"call_id":"call-1","generation":2,"actual_line_id":"sim-2"}}]}}"#
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let result = try decoder.decode(ClientEventEnvelope.self, from: Data(raw.utf8))
        XCTAssertEqual(result.body.events?.first?.payload.actualLineId, "sim-2")
        XCTAssertEqual(result.body.events?.first?.payload.generation, 2)
    }
    @MainActor func testRecordingSavesBothChannelsAndCanBeDeleted() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = CloudCallRecorder(directory: folder, clock: { 0 })
        recorder.bind(owner: SessionOwner(accountId: "recording-account", principalId: "owner", deviceId: "iphone"))
        recorder.start(); XCTAssertTrue(recorder.recording)
        let up = Data((0..<160).flatMap { _ in [UInt8(0), UInt8(64)] })
        let down = Data((0..<160).flatMap { _ in [UInt8(0), UInt8(192)] })
        recorder.append(up, remote: false); recorder.append(down, remote: true)
        try await Task.sleep(for: .milliseconds(100))
        recorder.stop()
        for _ in 0..<500 { if !recorder.saving { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(recorder.saving)
        XCTAssertFalse(recorder.recording)
        let recording = try XCTUnwrap(recorder.recordings.first)
        let file = try AVAudioFile(forReading: recording.url)
        XCTAssertEqual(file.processingFormat.channelCount, 2)
        XCTAssertEqual(recording.duration, 0.02, accuracy: 0.001, "An empty media queue must not manufacture recorded audio")
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 160))
        try file.read(into: buffer)
        let channels = try XCTUnwrap(buffer.floatChannelData)
        XCTAssertEqual(channels[0][0], 0.5, accuracy: 0.001)
        XCTAssertEqual(channels[1][0], -0.5, accuracy: 0.001)
        recorder.delete(recording)
        XCTAssertTrue(recorder.recordings.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recording.url.path))
    }
    @MainActor func testRecordingRetainsBothDirectionsOfBurstsAndFlushesTailImmediately() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = CloudCallRecorder(directory: folder, clock: { 0 })
        recorder.bind(owner: SessionOwner(accountId: "recording-account", principalId: "owner", deviceId: "iphone"))
        recorder.start()
        // Two seconds delivered in separate directional bursts, then stop without a timer tick.
        for remote in [true, false] {
            for index in 0..<100 {
                let value = UInt16(bitPattern: Int16(remote ? -4096 - index : 4096 + index))
                let frame = Data((0..<160).flatMap { _ in [UInt8(value & 255), UInt8(value >> 8)] })
                recorder.append(frame, remote: remote)
            }
        }
        recorder.stop()
        for _ in 0..<500 { if !recorder.saving { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(recorder.saving)
        let item = try XCTUnwrap(recorder.recordings.first)
        XCTAssertEqual(item.channels, 2); XCTAssertEqual(item.duration, 2, accuracy: 0.0001)
        let file = try AVAudioFile(forReading: item.url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_000))
        try file.read(into: buffer); XCTAssertEqual(buffer.frameLength, 16_000)
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for index in 0..<100 {
            XCTAssertEqual(channels[0][index * 160], Float(4096 + index) / 32768, accuracy: 0.0001)
            XCTAssertEqual(channels[1][index * 160], Float(-4096 - index) / 32768, accuracy: 0.0001)
        }
        let paths = try FileManager.default.subpathsOfDirectory(atPath: folder.path)
        XCTAssertEqual(paths.filter { $0.hasSuffix(".caf") }.count, 1)
        XCTAssertFalse(paths.contains { $0.hasSuffix(".pcm") }, "No raw PCM remains after a successful save")
    }
    @MainActor func testRecordingPlaybackCannotChangeTheSessionDuringCalls() {
        var prepared = 0
        let player = CloudRecordingPlayer(preparePlayback: { prepared += 1; throw CocoaError(.fileReadUnknown) })
        let item = CallRecording(url: URL(fileURLWithPath: "/unused-recording.caf"), created: Date(), duration: 1, channels: 2)
        player.toggle(item, isInCall: true)
        XCTAssertEqual(prepared, 0); XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.message, "通话结束后可播放录音")
        player.toggle(item, isInCall: false)
        XCTAssertEqual(prepared, 1); XCTAssertFalse(player.isPlaying)
        player.toggle(item, isInCall: true)
        XCTAssertEqual(prepared, 1)
    }
    @MainActor func testCallToolsStayOffUntilActiveAudioExists() {
        let audio = CloudAudioController(api: CloudAPI())
        XCTAssertFalse(audio.canUseTools)
        audio.startRecording()
        XCTAssertFalse(audio.recorder.recording)
        audio.endCall()
        XCTAssertFalse(audio.interpreter.enabled)
    }
    @MainActor func testToolsCanBeArmedBeforeFirstPacketAndDoNotFollowAnotherCall() {
        let audio = CloudAudioController(api: CloudAPI())
        let auth = SessionCredentials(accessToken: "fixture", session: .init(sessionId: "s", accountId: "a",
            principalId: "p", deviceId: "d", absoluteExpiresAt: Date().timeIntervalSince1970 * 1000 + 60_000))
        let gateway = GatewayDTO(gatewayId: "g", kind: "u30air", online: true, capabilities: ["media"], lines: [])
        var call = CallDTO(gatewayId: "g", callId: "call", generation: 1, actualLineId: "sim-1", state: "active", peer: "", startedAt: 0)
        audio.update(call: call, auth: auth, gateway: gateway)
        XCTAssertTrue(audio.canUseTools)
        audio.startRecording()
        XCTAssertTrue(audio.recordingPending)
        XCTAssertFalse(audio.recorder.recording)
        audio.update(call: call, auth: auth, gateway: gateway)
        XCTAssertTrue(audio.recordingSelected)
        audio.stopRecording()
        XCTAssertFalse(audio.recordingSelected)
        audio.startRecording()
        call.generation += 1
        audio.update(call: call, auth: auth, gateway: gateway)
        XCTAssertFalse(audio.recordingSelected)
        call.state = "held"
        audio.update(call: call, auth: auth, gateway: gateway)
        XCTAssertFalse(audio.canUseTools)
        audio.endCall()
    }
}
