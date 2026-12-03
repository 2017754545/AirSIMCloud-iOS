import Foundation

/// Retains a system mute pressed before the authoritative call snapshot arrives.
struct CallMuteRegistry {
    enum Decision: Equatable { case unknown, pending, apply }
    private struct Entry { var pending: Bool? }
    private var entries: [UUID: Entry] = [:]
    var ids: Set<UUID> { Set(entries.keys) }
    func contains(_ id: UUID) -> Bool { entries[id] != nil }
    mutating func register(_ id: UUID) {
        if entries[id] == nil { entries[id] = Entry() }
    }
    mutating func receive(_ id: UUID, muted: Bool, bound: Bool) -> Decision {
        guard entries[id] != nil else { return .unknown }
        if bound { entries[id]?.pending = nil; return .apply }
        entries[id]?.pending = muted
        return .pending
    }
    mutating func bind(_ id: UUID) -> Bool? {
        let pending = entries[id]?.pending
        entries[id]?.pending = nil
        return pending
    }
    mutating func remove(_ id: UUID) { entries.removeValue(forKey: id) }
}
