import Foundation
import Observation
@preconcurrency import AVFAudio

struct CallRecording: Identifiable {
    let url: URL
    let created: Date
    let duration: TimeInterval
    var id: String { url.lastPathComponent }
}

/// Stereo CAF: left is this iPhone, right is the remote caller. No cloud upload.
@Observable @MainActor final class CloudCallRecorder {
    private(set) var recording = false
    private(set) var startedAt: Date?
    private(set) var recordings: [CallRecording] = []
    var message: String?
    private var file: AVAudioFile?
    private var timer: Task<Void, Never>?
    private var uplink: [Data] = []
    private var downlink: [Data] = []
    private var activeURL: URL?
    private let directory: URL
    init(directory: URL? = nil) {
        self.directory = directory ?? URL.documentsDirectory.appendingPathComponent("CallRecordings", isDirectory: true)
    }
    func start() {
        guard !recording else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var folder = directory
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            let url = directory.appendingPathComponent(UUID().uuidString + ".caf")
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8_000,
                AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false]
            file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
            activeURL = url; uplink = []; downlink = []; startedAt = Date(); recording = true; message = nil
            timer = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
                    guard let self, self.recording else { return }
                    self.writeFrame()
                }
            }
        } catch { file = nil; message = "无法开始录音，请检查本机存储空间" }
    }
    func append(_ data: Data, remote: Bool) {
        guard recording, data.count == 320 else { return }
        if remote { if downlink.count < 8 { downlink.append(data) } }
        else { if uplink.count < 8 { uplink.append(data) } }
    }
    private func writeFrame() {
        guard !uplink.isEmpty || !downlink.isEmpty else { return }
        guard let file, let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 8_000, channels: 2, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160), let channels = buffer.floatChannelData else { return }
        for channel in 0..<2 {
            let data = channel == 0 ? (uplink.isEmpty ? Data(repeating: 0, count: 320) : uplink.removeFirst()) : (downlink.isEmpty ? Data(repeating: 0, count: 320) : downlink.removeFirst())
            let bytes = [UInt8](data)
            for i in 0..<160 { channels[channel][i] = Float(Int16(bitPattern: UInt16(bytes[2 * i]) | UInt16(bytes[2 * i + 1]) << 8)) / 32768 }
        }
        buffer.frameLength = 160
        do { try file.write(from: buffer) }
        catch { stop(); message = "录音因存储错误停止，已保留可用部分" }
    }
    func stop() {
        guard recording else { return }
        recording = false; timer?.cancel(); timer = nil; file = nil
        uplink = []; downlink = []; activeURL = nil; startedAt = nil
        message = "录音已保存到此 iPhone"; reload()
    }
    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        recordings = urls.filter { $0.pathExtension == "caf" && $0 != activeURL }.compactMap { url in
            guard let file = try? AVAudioFile(forReading: url) else { return nil }
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return CallRecording(url: url, created: date, duration: Double(file.length) / file.fileFormat.sampleRate)
        }.sorted { $0.created > $1.created }
    }
    func delete(_ item: CallRecording) {
        guard item.url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else { return }
        do { try FileManager.default.removeItem(at: item.url); reload() }
        catch { message = "未能删除录音，请稍后重试" }
    }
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
