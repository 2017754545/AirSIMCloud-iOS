import Foundation
import CryptoKit

/// Routing preferences belong to the signed-in account/member/device, never a login token.
@MainActor final class LinePreferences {
    private let defaults: UserDefaults?
    init(defaults: UserDefaults?) { self.defaults = defaults }
    private func key(_ owner: SessionOwner, sms: Bool) -> String {
        let identity = [owner.accountId, owner.principalId, owner.deviceId]
        let data = try! JSONEncoder().encode(identity)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return "voxora.routing.v1.\(hash).\(sms ? "sms" : "call")"
    }
    func load(_ owner: SessionOwner, sms: Bool) -> String? { defaults?.string(forKey: key(owner, sms: sms)) }
    func save(_ id: String?, owner: SessionOwner, sms: Bool) {
        if let id { defaults?.set(id, forKey: key(owner, sms: sms)) }
        else { defaults?.removeObject(forKey: key(owner, sms: sms)) }
    }
}
