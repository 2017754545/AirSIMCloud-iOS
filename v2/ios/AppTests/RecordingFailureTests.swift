import XCTest
import Synchronization
import AVFAudio
@testable import AirSIMCloudV2

@MainActor final class RecordingFailureTests: XCTestCase {
    private let frame = Data((0..<160).flatMap { _ in [UInt8(0), UInt8(64)] })
    private func waitUntil(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return predicate()
    }
    func testPCMWriteFailureStopsVisibleRecordingAndPreservesWrittenAudio() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let writes = Mutex(0)
        let recorder = CloudCallRecorder(directory: folder, clock: { 0 }, writePCM: { handle, bytes in
            let index = writes.withLock { $0 += 1; return $0 }
            guard index == 1 else { throw CocoaError(.fileWriteOutOfSpace) }
            try handle.write(contentsOf: bytes)
        })
        recorder.start()
        recorder.append(frame, remote: false)
        recorder.append(frame, remote: true)
        let stopped = await waitUntil { !recorder.recording && !recorder.saving }
        XCTAssertTrue(stopped, "A failed writer must stop claiming to record without waiting for the user to tap stop")
        if !stopped { recorder.stop(); _ = await waitUntil { !recorder.saving } }
        XCTAssertEqual(recorder.message, "录音已保存，但部分音频未能写入")
        let item = try XCTUnwrap(recorder.recordings.first)
        XCTAssertEqual(item.channels, 2)
        XCTAssertEqual(item.duration, 0.02, accuracy: 0.001)
        let file = try AVAudioFile(forReading: item.url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 160))
        try file.read(into: buffer)
        let samples = try XCTUnwrap(buffer.floatChannelData)
        XCTAssertEqual(samples[0][0], 0.5, accuracy: 0.001)
        XCTAssertEqual(samples[1][0], 0, accuracy: 0.001)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
    }
    func testSaturatedWriterStopsVisibleRecordingAndFinalizesItsBoundedQueue() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let release = DispatchSemaphore(value: 0), writes = Mutex(0)
        defer { release.signal() }
        let recorder = CloudCallRecorder(directory: folder, clock: { 0 }, writePCM: { handle, bytes in
            if writes.withLock({ $0 += 1; return $0 == 1 }) { _ = release.wait(timeout: .now() + 5) }
            try handle.write(contentsOf: bytes)
        })
        recorder.start()
        for _ in 0..<1_502 { recorder.append(frame, remote: false) }
        let stopped = await waitUntil { !recorder.recording }
        XCTAssertTrue(stopped, "Saturation must become visible before the blocked disk write recovers")
        release.signal()
        if recorder.recording { recorder.stop() }
        let saved = await waitUntil { !recorder.saving }
        XCTAssertTrue(saved)
        XCTAssertEqual(recorder.message, "录音已保存，但部分音频未能写入")
        let item = try XCTUnwrap(recorder.recordings.first)
        XCTAssertLessThanOrEqual(item.duration, 30.001, "The writer queue must stay bounded at 1,500 20ms frames")
        XCTAssertEqual(item.channels, 2)
    }
}
