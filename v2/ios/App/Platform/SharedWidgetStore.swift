import Foundation
import CryptoKit
import WidgetKit
import AirSIMDomain

@MainActor enum SharedWidgetStore {
    private static let group = "group.com.voxora.ios"
    private static let key = "voxora.widget.snapshot.v1"
    private static var defaults: UserDefaults? {
        guard Bundle.main.bundleIdentifier == "com.voxora.ios" else { return nil }
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil else { return nil }
        return UserDefaults(suiteName: group)
    }
    static func clear() {
        TaskLiveActivity.clear()
        guard Bundle.main.bundleIdentifier == "com.voxora.ios" else { return }
        defaults?.removeObject(forKey: key)
        WidgetCenter.shared.reloadAllTimelines()
    }
    static func save(auth: SessionCredentials, gateways: [GatewayDTO], messageCount: Int? = nil, voicemailCount: Int? = nil, now: Date = Date()) {
        guard let defaults else { return }
        func digest(_ parts: [String]) -> String? {
            guard let bytes = try? JSONEncoder().encode(parts) else { return nil }
            return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        }
        guard let owner = digest([auth.owner.accountId, auth.owner.principalId, auth.owner.deviceId]),
              let session = digest([auth.identity]) else { clear(); return }
        let prior = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
        let sameOwner = prior?.ownerDigest == owner && prior?.sessionDigest == session && prior?.isValid(at: now) == true
        let snapshot = WidgetSnapshot(ownerDigest: owner, sessionDigest: session, updatedAt: now,
            gatewayCount: gateways.count, onlineCount: gateways.filter(\.online).count,
            messageCount: messageCount ?? (sameOwner ? prior?.messageCount ?? 0 : 0),
            voicemailCount: voicemailCount ?? (sameOwner ? prior?.voicemailCount ?? 0 : 0))
        guard snapshot.isValid(at: now), let data = try? JSONEncoder().encode(snapshot) else { clear(); return }
        // A single value replaces scope and counts together; no cross-key race
        // can combine a new login marker with a previous tenant's data.
        defaults.set(data, forKey: key)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
