import Foundation
import Observation
import CryptoKit
@preconcurrency import AVFAudio

struct CallRecording: Identifiable {
    let url: URL
    let created: Date
    let duration: TimeInterval
    let channels: Int
    var id: String { url.lastPathComponent }
}

// Only this serial queue touches PCM files. Directional sample clocks are independent;
// network bursts never compete for eight slots or a UI timer's next 20ms tick.
private final class CallRecordingWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "voxora.recording.writer", qos: .utility)
    private let lock = NSLock()
    private var queued = 0
    private var accepting = true
    private var partial = false
    private let url: URL
    private let raw: [URL]
    private var handles: [FileHandle]
    private let created = Date()
    private let began: TimeInterval
    private let writePCM: @Sendable (FileHandle, Data) throws -> Void
    private let onFailure: @Sendable () -> Void
    private var segments: [String?] = [nil, nil]
    private var positions: [UInt64] = [0, 0]
    init(url: URL, began: TimeInterval, writePCM: @escaping @Sendable (FileHandle, Data) throws -> Void,
         onFailure: @escaping @Sendable () -> Void) throws {
        self.url = url; self.began = began
        self.writePCM = writePCM; self.onFailure = onFailure
        let paths = ["local", "remote"].map { url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\($0).pcm") }
        raw = paths
        var opened: [FileHandle] = []
        do {
            for path in paths {
                guard FileManager.default.createFile(atPath: path.path, contents: nil,
                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication, .posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
                opened.append(try FileHandle(forWritingTo: path))
            }
        } catch { for file in opened { try? file.close() }; for path in paths { try? FileManager.default.removeItem(at: path) }; throw error }
        handles = opened
    }
    func append(_ data: Data, remote: Bool, segment: String, at arrival: TimeInterval) {
        lock.lock()
        guard accepting else { lock.unlock(); return }
        guard queued < 1_500 else { lock.unlock(); fail(); return }
        queued += 1; lock.unlock()
        queue.async { [self] in
            defer { lock.lock(); queued -= 1; lock.unlock() }
            let channel = remote ? 1 : 0
            if segments[channel] != segment {
                segments[channel] = segment
                let offset = UInt64(max(0, floor((arrival - began) * 50))) * 320
                positions[channel] = max(positions[channel], offset)
            }
            do {
                try handles[channel].seek(toOffset: positions[channel])
                try writePCM(handles[channel], data)
                positions[channel] += UInt64(data.count)
            } catch { fail() }
        }
    }
    private func fail() {
        lock.lock(); let notify = !partial; partial = true; accepting = false; lock.unlock()
        if notify { onFailure() }
    }
    func finish(_ completion: @escaping @Sendable (Bool, Bool) -> Void) {
        lock.lock(); accepting = false; lock.unlock()
        queue.async { [self] in
            let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent)")
            do {
                for handle in handles { try handle.close() }; handles = []
                let input = try raw.map { try FileHandle(forReadingFrom: $0) }
                defer { for handle in input { try? handle.close() } }
                let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8_000,
                    AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
                var output: AVAudioFile? = try AVAudioFile(forWriting: temporary, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 8_000, channels: 2, interleaved: false),
                      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096), let samples = buffer.floatChannelData else { throw CocoaError(.fileWriteUnknown) }
                var remaining = max(positions[0], positions[1]) / 2
                while remaining > 0 {
                    let count = Int(min(4_096, remaining))
                    for channel in 0..<2 {
                        let bytes = [UInt8](try input[channel].read(upToCount: count * 2) ?? Data())
                        for i in 0..<count {
                            samples[channel][i] = i * 2 + 1 < bytes.count
                                ? Float(Int16(bitPattern: UInt16(bytes[2*i]) | UInt16(bytes[2*i+1]) << 8)) / 32768 : 0
                        }
                    }
                    buffer.frameLength = AVAudioFrameCount(count)
                    try output?.write(from: buffer); remaining -= UInt64(count)
                }
                output = nil
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication, .creationDate: created], ofItemAtPath: temporary.path)
                try FileManager.default.moveItem(at: temporary, to: url)
                for path in raw { try? FileManager.default.removeItem(at: path) }
                lock.lock(); let incomplete = partial; lock.unlock()
                completion(true, incomplete)
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                for path in raw { try? FileManager.default.removeItem(at: path) }
                completion(false, true)
            }
        }
    }
}

/// True stereo CAF: left is this iPhone, right is the remote caller. No cloud upload.
@Observable @MainActor final class CloudCallRecorder {
    private(set) var recording = false
    private(set) var saving = false
    private(set) var startedAt: Date?
    private(set) var recordings: [CallRecording] = []
    var message: String?
    private var writer: CallRecordingWriter?
    private var activeURL: URL?
    private var lastActivityUpdate: TimeInterval = 0
    private let root: URL
    private var owner: SessionOwner?
    private var directory: URL? {
        guard let owner, let scope = try? JSONEncoder().encode([owner.accountId, owner.principalId, owner.deviceId]) else { return nil }
        let name = SHA256.hash(data: scope).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(name, isDirectory: true)
    }
    private let clock: @Sendable () -> TimeInterval
    private let writePCM: @Sendable (FileHandle, Data) throws -> Void
    init(directory: URL? = nil, clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         writePCM: @escaping @Sendable (FileHandle, Data) throws -> Void = { try $0.write(contentsOf: $1) }) {
        self.root = directory ?? URL.documentsDirectory.appendingPathComponent("CallRecordings", isDirectory: true)
        self.clock = clock
        self.writePCM = writePCM
    }
    func bind(owner: SessionOwner?) {
        guard self.owner != owner else { return }
        stop()
        self.owner = owner
        recordings = []; message = nil
        reload()
    }
    func start() {
        guard !recording, !saving, let directory else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var folder = directory
            var values = URLResourceValues(); values.isExcludedFromBackup = true; try folder.setResourceValues(values)
            let url = directory.appendingPathComponent(UUID().uuidString + ".caf")
            writer = try CallRecordingWriter(url: url, began: clock(), writePCM: writePCM) { [weak self] in
                Task { @MainActor in
                    guard let self, self.activeURL == url, self.recording else { return }
                    self.stop()
                }
            }
            activeURL = url; startedAt = Date(); recording = true; message = nil
            lastActivityUpdate = clock()
            if let startedAt { TaskLiveActivity.set(.recording, stage: .active, startedAt: startedAt) }
        } catch { writer = nil; message = "无法开始录音，请检查本机存储空间" }
    }
    func append(_ data: Data, remote: Bool, segment: String = "continuous") {
        guard recording, data.count == 320 else { return }
        writer?.append(data, remote: remote, segment: segment, at: clock())
        if let startedAt, clock() - lastActivityUpdate >= 30 {
            lastActivityUpdate = clock()
            TaskLiveActivity.set(.recording, stage: .active, startedAt: startedAt)
        }
    }
    func stop() {
        guard recording, let writer else { return }
        let savedOwner = owner
        TaskLiveActivity.set(.recording, stage: .saving, startedAt: startedAt ?? Date())
        recording = false; saving = true; self.writer = nil; startedAt = nil
        message = "正在保存双方录音…"
        writer.finish { [weak self] success, partial in
            Task { @MainActor in
                guard let self else { return }
                self.saving = false; self.activeURL = nil
                if self.owner == savedOwner {
                    TaskLiveActivity.set(.recording, stage: success ? .completed : .failed, startedAt: Date())
                    self.message = success ? (partial ? "录音已保存，但部分音频未能写入" : "双方录音已保存到此 iPhone") : "录音保存失败，临时音频已清理"
                }
                self.reload()
            }
        }
    }
    func reload() {
        guard let directory else { recordings = []; return }
        // A crash may leave private PCM or a partially assembled CAF behind.
        // Remove only our exact scratch names; preserve active/final recordings.
        let all = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in all where url.lastPathComponent.hasPrefix(".") {
            var name = String(url.lastPathComponent.dropFirst())
            for suffix in [".local.pcm", ".remote.pcm"] where name.hasSuffix(suffix) { name = String(name.dropLast(suffix.count)) }
            guard name.hasSuffix(".caf"), UUID(uuidString: String(name.dropLast(4))) != nil,
                  name != activeURL?.lastPathComponent else { continue }
            try? FileManager.default.removeItem(at: url)
        }
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
        recordings = urls.filter { $0.pathExtension == "caf" && $0 != activeURL }.compactMap { url in
            guard let file = try? AVAudioFile(forReading: url) else { return nil }
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return CallRecording(url: url, created: date, duration: Double(file.length) / file.fileFormat.sampleRate, channels: Int(file.fileFormat.channelCount))
        }.sorted { $0.created > $1.created }
    }
    func delete(_ item: CallRecording) {
        guard let directory, item.url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else { return }
        do { try FileManager.default.removeItem(at: item.url); reload() }
        catch { message = "未能删除录音，请稍后重试" }
    }
    func eraseForDeletedAccount(_ expected: SessionOwner) throws {
        guard owner == expected, !recording, !saving, let directory else { throw CloudSessionError.sessionChanged }
        let safe = root.resolvingSymlinksInPath().appendingPathComponent(directory.lastPathComponent, isDirectory: true)
        guard directory.resolvingSymlinksInPath().standardizedFileURL == safe.standardizedFileURL else { throw CloudSessionError.sessionChanged }
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        recordings = []; message = nil
    }
}

/// Recordings use ordinary playback after the call, never the VoIP capture session.
@Observable @MainActor final class CloudRecordingPlayer {
    private var player: AVAudioPlayer?
    private(set) var playing: String?
    private(set) var message: String?
    var isPlaying: Bool { player?.isPlaying == true }
    private let preparePlayback: @MainActor () throws -> Void
    init(preparePlayback: @escaping @MainActor () throws -> Void = {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
    }) { self.preparePlayback = preparePlayback }
    func toggle(_ item: CallRecording, isInCall: Bool) {
        guard !isInCall else { stop(); message = "通话结束后可播放录音"; return }
        if playing == item.id && isPlaying { player?.pause(); return }
        do {
            try preparePlayback()
            if playing != item.id || player == nil {
                player?.stop(); player = try AVAudioPlayer(contentsOf: item.url)
            }
            guard player?.play() == true else { throw CocoaError(.fileReadUnknown) }
            playing = item.id; message = nil
        } catch { stop(); message = "无法播放这段录音，请稍后重试" }
    }
    func stop() { player?.stop(); player = nil; playing = nil }
}

struct CallQualityMetrics: Sendable {
    private(set) var receivedFrames = 0
    private(set) var sentFrames = 0
    private(set) var playbackDrops = 0
    private(set) var jitterMilliseconds: Double = 0
    private(set) var lastReceived: TimeInterval?
    var rttMilliseconds: Double?
    mutating func receive(at time: TimeInterval, played: Bool) {
        if let lastReceived {
            let deviation = abs((time - lastReceived) * 1000 - 20)
            jitterMilliseconds += (deviation - jitterMilliseconds) / 16
        }
        lastReceived = time; receivedFrames += 1
        if !played { playbackDrops += 1 }
    }
    mutating func sent() { sentFrames += 1 }
    func stale(at time: TimeInterval) -> Bool { lastReceived.map { time - $0 > 2 } ?? true }
}
