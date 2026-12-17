#if canImport(ActivityKit) && os(iOS)
import ActivityKit
import Foundation

/// Only generic task state enters system surfaces. No communication content,
/// numbers, account IDs, tokens or endpoint keys leave the private app store.
public struct VoxoraTaskActivity: ActivityAttributes, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable { case recording, voicemail }
    public enum Stage: String, Codable, Hashable, Sendable { case active, waiting, saving, completed, failed }
    public struct ContentState: Codable, Hashable, Sendable {
        public let stage: Stage
        public let startedAt: Date
        public let percent: Int?
        public init(stage: Stage, startedAt: Date, percent: Int? = nil) {
            self.stage = stage; self.startedAt = startedAt
            self.percent = percent.map { min(100, max(0, $0)) }
        }
    }
    public let kind: Kind
    public init(kind: Kind) { self.kind = kind }
}
#endif
