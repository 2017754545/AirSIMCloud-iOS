import Foundation
import Observation

enum CloudSessionError: LocalizedError {
    case signInRequired, refreshUnconfirmed, sessionChanged
    var errorDescription: String? {
        switch self {
        case .signInRequired: "会话已失效，请重新输入密码与验证器代码"
        case .refreshUnconfirmed: "安全续期结果未确认，请重新输入密码与验证器代码"
        case .sessionChanged: "登录状态已变化，请重新操作"
        }
    }
}

/// A single authority shared by HTTPS, foreground events, pushes and CallKit.
/// Consumed/ambiguous refresh tokens are never retried, including after a crash.
@Observable @MainActor final class CloudSessionCoordinator {
    private(set) var credentials: SessionCredentials?
    @ObservationIgnored var renew: ((SessionCredentials) async throws -> SessionCredentials)?
    @ObservationIgnored var discard: ((SessionCredentials) async -> Void)?
    @ObservationIgnored var didChange: ((SessionCredentials?, SessionCredentials?) -> Void)?
    @ObservationIgnored private let persist: (SessionCredentials) throws -> Void
    @ObservationIgnored private let erase: () throws -> Void
    @ObservationIgnored private let clock: () -> Double
    @ObservationIgnored private var rotation: Task<SessionCredentials, Error>?
    @ObservationIgnored private var epoch = UUID()
    @ObservationIgnored private var lastPersistedAt: Double = 0

    init(persist: @escaping (SessionCredentials) throws -> Void = SessionVault.save,
         erase: @escaping () throws -> Void = SessionVault.clear,
         clock: @escaping () -> Double = { Date().timeIntervalSince1970 * 1000 }) {
        self.persist = persist; self.erase = erase; self.clock = clock
    }
    func restore(_ stored: SessionCredentials?) throws {
        guard var stored else { return }
        // A prior process may have sent the token without saving the response.
        guard stored.refreshAttempted != true else { try erase(); return }
        if stored.localSessionId == nil { stored.localSessionId = UUID().uuidString; try persist(stored) }
        credentials = stored; lastPersistedAt = stored.verifiedAt ?? 0
    }
    func acceptLogin(_ response: SessionCredentials) throws {
        var next = response
        next.localSessionId = UUID().uuidString; next.verifiedAt = clock(); next.refreshAttempted = nil
        try persist(next)
        replace(next)
    }
    func clear() throws {
        try erase()
        replace(nil)
    }
    private func replace(_ next: SessionCredentials?) {
        let old = credentials
        epoch = UUID(); rotation?.cancel(); rotation = nil
        credentials = next; lastPersistedAt = next?.verifiedAt ?? 0
        didChange?(old, next)
    }
    #if DEBUG
    func usePreview(_ value: SessionCredentials) { replace(value) }
    #endif

    private func fresh(_ auth: SessionCredentials, now: Double) -> Bool {
        guard now < auth.session.absoluteExpiresAt - 60_000, let verified = auth.verifiedAt else { return false }
        return verified <= now + 60_000 && now - verified < 25 * 60_000
    }
    func authorize(_ supplied: SessionCredentials) async throws -> SessionCredentials {
        guard let current = credentials, current.identity == supplied.identity else { throw CloudSessionError.sessionChanged }
        if let rotation { return try await rotation.value }
        let now = clock()
        if fresh(current, now: now) { return current }
        guard let token = current.refreshToken, !token.isEmpty else {
            // Existing installations without a device grant can keep using their
            // access token until the server rejects it, but never beyond its cap.
            if now < current.session.absoluteExpiresAt,
               current.verifiedAt == nil || (current.verifiedAt! <= now + 60_000 && now - current.verifiedAt! < 30 * 60_000) { return current }
            try clear(); throw CloudSessionError.signInRequired
        }
        guard let expires = current.refreshExpiresAt, expires > now,
              let idle = current.refreshIdleExpiresAt, idle > now, idle <= expires, let renew else {
            try clear(); throw CloudSessionError.signInRequired
        }
        // Persist the one-shot boundary BEFORE the request. A locked Keychain
        // prevents sending; a crash or lost response cannot reuse this token.
        var pending = current
        pending.refreshToken = nil; pending.refreshAttempted = true
        try persist(pending)
        credentials = pending
        let version = epoch
        let task = Task { [self] in
            var issued: SessionCredentials?
            do {
                var next = try await renew(current)
                issued = next
                guard epoch == version else { throw CloudSessionError.sessionChanged }
                guard next.session.accountId == current.session.accountId,
                      next.session.principalId == current.session.principalId,
                      next.session.deviceId == current.session.deviceId,
                      next.session.sessionId != current.session.sessionId,
                      !next.accessToken.isEmpty, next.accessToken != current.accessToken,
                      let nextToken = next.refreshToken, !nextToken.isEmpty, nextToken != token,
                      let nextExpires = next.refreshExpiresAt, nextExpires <= expires,
                      let nextIdle = next.refreshIdleExpiresAt, nextIdle <= nextExpires,
                      nextIdle > clock(), next.session.absoluteExpiresAt > clock(),
                      next.session.absoluteExpiresAt <= nextExpires else { throw CloudError.invalidResponse }
                next.localSessionId = current.identity; next.verifiedAt = clock(); next.refreshAttempted = nil
                try persist(next)
                let old = credentials
                credentials = next; lastPersistedAt = next.verifiedAt ?? 0; rotation = nil
                didChange?(old, next)
                return next
            } catch {
                if epoch == version {
                    // pending is already persisted without a reusable refresh token.
                    try? erase()
                    rotation = nil
                    replace(nil)
                }
                if let issued { await discard?(issued) }
                if epoch != version, credentials != nil { throw CloudSessionError.sessionChanged }
                throw CloudSessionError.refreshUnconfirmed
            }
        }
        rotation = task
        return try await task.value
    }
    func authenticated(_ auth: SessionCredentials) {
        guard var current = credentials, rotation == nil, current.accessToken == auth.accessToken else { return }
        current.verifiedAt = clock()
        credentials = current
        if clock() - lastPersistedAt >= 60_000 {
            do { try persist(current); lastPersistedAt = current.verifiedAt ?? 0 } catch { /* Remains conservative after relaunch. */ }
        }
    }
    func authorizeMediaStop(owner: SessionOwner) async throws -> SessionCredentials {
        guard let current = credentials, current.owner == owner else { throw CloudSessionError.sessionChanged }
        return try await authorize(current)
    }
    func rejected(_ auth: SessionCredentials) {
        guard credentials?.accessToken == auth.accessToken, rotation == nil else { return }
        try? erase(); replace(nil)
    }
    func eventAuthorizationEnded(_ auth: SessionCredentials) {
        guard let current = credentials, current.accessToken == auth.accessToken, rotation == nil else { return }
        // A fresh access token being rejected is a revocation, not an expiry.
        if fresh(current, now: clock()) { rejected(auth) }
        // An idle/expired token is renewed once by the next connection attempt.
    }
}
