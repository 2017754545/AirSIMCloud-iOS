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
    func testReloadPurgesOrphanScratchButPreservesLiveWriterAndOtherFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = CloudCallRecorder(directory: folder, clock: { 0 })
        recorder.bind(owner: SessionOwner(accountId: "scratch", principalId: "owner", deviceId: "iphone"))
        recorder.start()
        let live = try FileManager.default.subpathsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".pcm") }
        XCTAssertEqual(live.count, 2)
        let scope = try XCTUnwrap(live.first).split(separator: "/").dropLast().joined(separator: "/")
        let directory = folder.appendingPathComponent(scope)
        let orphan = directory.appendingPathComponent(".\(UUID().uuidString).caf.local.pcm")
        let other = directory.appendingPathComponent("notes.txt")
        try Data([1, 2]).write(to: orphan); try Data([3]).write(to: other)
        recorder.reload()
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        for path in live { XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path)) }
        recorder.append(frame, remote: false); recorder.stop()
        let saved = await waitUntil { !recorder.saving }; XCTAssertTrue(saved)
        XCTAssertEqual(recorder.recordings.count, 1)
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
        recorder.bind(owner: SessionOwner(accountId: "recording-account", principalId: "owner", deviceId: "iphone"))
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
        let paths = try FileManager.default.subpathsOfDirectory(atPath: folder.path)
        XCTAssertEqual(paths.filter { $0.hasSuffix(".caf") }.count, 1)
        XCTAssertFalse(paths.contains { $0.hasSuffix(".pcm") })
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
        recorder.bind(owner: SessionOwner(accountId: "recording-account", principalId: "owner", deviceId: "iphone"))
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
    func testRecordingsStayWithTheirAccountPrincipalAndDeviceAcrossLogoutAndRestart() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let owner = SessionOwner(accountId: "account-a", principalId: "owner", deviceId: "iphone")
        let recorder = CloudCallRecorder(directory: folder, clock: { 0 })
        recorder.start(); XCTAssertFalse(recorder.recording, "A logged-out recorder must not accept audio")
        recorder.bind(owner: owner); recorder.start(); recorder.append(frame, remote: false); recorder.stop()
        let saved = await waitUntil { !recorder.saving }; XCTAssertTrue(saved)
        let item = try XCTUnwrap(recorder.recordings.first)
        // Old releases did not record an owner. Retain those files without assigning them to the next login.
        let legacy = folder.appendingPathComponent("legacy.caf")
        try FileManager.default.copyItem(at: item.url, to: legacy)
        for other in [nil, SessionOwner(accountId: "account-b", principalId: "owner", deviceId: "iphone"),
                      SessionOwner(accountId: "account-a", principalId: "other", deviceId: "iphone"),
                      SessionOwner(accountId: "account-a", principalId: "owner", deviceId: "other-phone")] as [SessionOwner?] {
            recorder.bind(owner: other); recorder.reload(); XCTAssertTrue(recorder.recordings.isEmpty)
            recorder.delete(item); XCTAssertTrue(FileManager.default.fileExists(atPath: item.url.path))
        }
        let restarted = CloudCallRecorder(directory: folder)
        restarted.bind(owner: owner); XCTAssertEqual(restarted.recordings.map(\.id), [item.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path))
    }
    func testOldRecordingCompletionCannotPopulateTheNextAccount() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let recorder = CloudCallRecorder(directory: folder, clock: { 0 }, writePCM: { handle, bytes in
            _ = release.wait(timeout: .now() + 5); try handle.write(contentsOf: bytes)
        })
        let first = SessionOwner(accountId: "a", principalId: "p", deviceId: "d")
        recorder.bind(owner: first); recorder.start(); recorder.append(frame, remote: false)
        recorder.bind(owner: SessionOwner(accountId: "b", principalId: "p", deviceId: "d"))
        XCTAssertFalse(recorder.recording); XCTAssertTrue(recorder.recordings.isEmpty)
        release.signal(); let saved = await waitUntil { !recorder.saving }; XCTAssertTrue(saved)
        XCTAssertTrue(recorder.recordings.isEmpty); XCTAssertNil(recorder.message)
        recorder.bind(owner: first); XCTAssertEqual(recorder.recordings.count, 1)
    }
}
