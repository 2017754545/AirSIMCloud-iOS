import XCTest
import AVFAudio
@testable import AirSIMCloudV2

final class CallToolsTests: XCTestCase {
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
        let recorder = CloudCallRecorder(directory: folder)
        recorder.start(); XCTAssertTrue(recorder.recording)
        let up = Data((0..<160).flatMap { _ in [UInt8(0), UInt8(64)] })
        let down = Data((0..<160).flatMap { _ in [UInt8(0), UInt8(192)] })
        recorder.append(up, remote: false); recorder.append(down, remote: true)
        try await Task.sleep(for: .milliseconds(100))
        recorder.stop()
        XCTAssertFalse(recorder.recording)
        let recording = try XCTUnwrap(recorder.recordings.first)
        let file = try AVAudioFile(forReading: recording.url)
        XCTAssertEqual(file.processingFormat.channelCount, 2)
        XCTAssertGreaterThan(recording.duration, 0)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 160))
        try file.read(into: buffer)
        let channels = try XCTUnwrap(buffer.floatChannelData)
        XCTAssertEqual(channels[0][0], 0.5, accuracy: 0.001)
        XCTAssertEqual(channels[1][0], -0.5, accuracy: 0.001)
        recorder.delete(recording)
        XCTAssertTrue(recorder.recordings.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recording.url.path))
    }
    @MainActor func testCallToolsStayOffUntilActiveAudioExists() {
        let audio = CloudAudioController(api: CloudAPI())
        XCTAssertFalse(audio.canUseTools)
        audio.startRecording()
        XCTAssertFalse(audio.recorder.recording)
        audio.endCall()
        XCTAssertFalse(audio.interpreter.enabled)
    }
}
