import Foundation
import Observation

struct AccountDeletionAcknowledgement: Decodable, Sendable {
    let deleted: Bool
    let accountId: String
    let principalId: String
    func permits(_ owner: SessionOwner) -> Bool {
        deleted && accountId.utf8.elementsEqual(owner.accountId.utf8) && principalId.utf8.elementsEqual(owner.principalId.utf8)
    }
}
@Observable @MainActor final class AccountManager {
    var profile: AccountProfile?
    var members: [AccountMember] = []
    var sessions: [AccountSession] = []
    var created: OneTimeMemberCredentials?
    var errorMessage: String?
    var needsReauthentication = false
    private(set) var busy = false
    private(set) var loading = false
    private(set) var loadingProfile = false
    private(set) var hasMoreSessions = false
    private var nextSession: String?
    private var profileIdentity: String?
    private var profileRequest = UUID()

    func canManageMembers(_ store: CloudStore) -> Bool {
        guard let auth = store.credentials, let profile else { return false }
        let requiresPlatformGrant = Bundle.main.object(forInfoDictionaryKey: "VoxoraDistribution") as? String == "testflight"
        let granted = requiresPlatformGrant ? profile.platformAdministrator == true : (profile.platformAdministrator ?? true)
        return profile.role == .owner && granted && profileMatches(profile, auth)
    }

    func canManageGateways(_ store: CloudStore) -> Bool {
        guard let auth = store.credentials, let profile else { return false }
        return profile.role != .viewer && profileMatches(profile, auth)
    }

    private func profileMatches(_ profile: AccountProfile, _ auth: SessionCredentials) -> Bool {
        profile.accountId.utf8.elementsEqual(auth.session.accountId.utf8)
            && profile.principalId.utf8.elementsEqual(auth.session.principalId.utf8)
            && profile.sessionId.utf8.elementsEqual(auth.session.sessionId.utf8)
    }

    func loadProfile(_ store: CloudStore) async {
        guard !Task.isCancelled else { return }
        let request = UUID(); profileRequest = request; loadingProfile = true; errorMessage = nil
        defer { if profileRequest == request { loadingProfile = false } }
        #if DEBUG
        if store.previewMode {
            if profileIdentity != store.credentials?.identity { created = nil }
            ScreenshotHost.fillAccount(self, store: store); profileIdentity = store.credentials?.identity; return
        }
        #endif
        profile = nil; members = []
        guard !store.previewMode, let auth = store.credentials else {
            created = nil; profileIdentity = nil; return
        }
        if profileIdentity != auth.identity { created = nil }
        profileIdentity = auth.identity
        do {
            let result = try await store.api.get(AccountProfile.self, path: "account", auth: auth)
            guard !Task.isCancelled, profileRequest == request, sameSession(store, auth) else { return }
            guard let current = store.credentials, profileMatches(result, current) else { throw CloudError.invalidResponse }
            profile = result
            if !canManageMembers(store) { created = nil }
        } catch { if profileRequest == request { handle(error, store: store, auth: auth) } }
    }
    func loadMembers(_ store: CloudStore) async {
        #if DEBUG
        if store.previewMode { return }
        #endif
        guard !store.previewMode, let auth = store.credentials, !loading, canManageMembers(store) else { members = []; return }
        loading = true; defer { loading = false }
        do {
            let result = try await store.api.get(AccountMembersResponse.self, path: "members", auth: auth)
            guard sameSession(store, auth) else { return }
            members = result.members
        } catch { handle(error, store: store, auth: auth) }
    }
    func loadSessions(_ store: CloudStore, reset: Bool = true) async {
        #if DEBUG
        if store.previewMode { ScreenshotHost.fillAccount(self, store: store); return }
        #endif
        guard !store.previewMode, let auth = store.credentials, !loading else { return }
        if !reset && !hasMoreSessions { return }
        let cursor = reset ? nil : nextSession
        loading = true; defer { loading = false }
        do {
            let path = "sessions?limit=50" + (cursor.map { "&before=\(CloudAPI.component($0))" } ?? "")
            let result = try await store.api.get(AccountSessionsResponse.self, path: path, auth: auth)
            guard sameSession(store, auth) else { return }
            if reset { sessions = result.sessions }
            else {
                let known = Set(sessions.map(\.id))
                sessions.append(contentsOf: result.sessions.filter { !known.contains($0.id) })
            }
            nextSession = result.nextBefore
            hasMoreSessions = result.sessions.count == 50 && result.nextBefore != nil && result.nextBefore != cursor
        } catch { handle(error, store: store, auth: auth) }
    }
    func createMember(_ store: CloudStore, principal: String, name: String, role: AccountRole, email: String = "") async -> Bool {
        let principal = principal.lowercased()
        guard !busy, !store.previewMode, let auth = store.credentials, canManageMembers(store),
              AccountFormValidation.username(principal), AccountFormValidation.name(name) else { return false }
        guard profile?.loginVerification != .email || AccountFormValidation.email(email) else { return false }
        busy = true; defer { busy = false }
        do {
            let result = try await store.api.post(OneTimeMemberCredentials.self, path: "members",
                body: ["principal_id": principal, "username": principal.lowercased(), "display_name": name, "role": role.rawValue, "email": email, "credentials_format": "password-v1"], auth: auth)
            guard sameSession(store, auth), result.principalId == principal, result.role == role,
                  !result.temporaryPassword.isEmpty,
                  (result.verification == .password || result.verification == .email || result.totpUri?.hasPrefix("otpauth://totp/") == true) else { throw CloudError.invalidResponse }
            created = result
            await loadMembers(store)
            return true
        } catch {
            if (error as? CloudError)?.status == nil, sameSession(store, auth), !Task.isCancelled {
                errorMessage = "创建结果尚未确认。请先刷新成员列表，一次性账号资料不会重复返回。"
            } else { handle(error, store: store, auth: auth) }
            return false
        }
    }
    func updateMember(_ store: CloudStore, member: AccountMember, role: AccountRole, status: MemberStatus) async -> Bool {
        guard !busy, !store.previewMode, let auth = store.credentials, canManageMembers(store), member.status != .revoked else { return false }
        busy = true; defer { busy = false }
        do {
            let result = try await store.api.post(MemberMutationResponse.self, path: "members/\(CloudAPI.component(member.id))",
                body: ["role": role.rawValue, "status": status.rawValue], auth: auth)
            guard sameSession(store, auth), result.principalId == member.id, result.role == role, result.status == status else {
                throw CloudError.invalidResponse
            }
            if member.id == auth.session.principalId, !result.duplicate { store.clearLocalSession() }
            else { await loadMembers(store) }
            return true
        } catch { handle(error, store: store, auth: auth); return false }
    }
    func changePassword(_ store: CloudStore, password: String) async -> Bool {
        guard !busy, !store.previewMode, let auth = store.credentials, AccountFormValidation.password(password) else { return false }
        busy = true; defer { busy = false }
        do {
            let result = try await store.api.post(PasswordChangeResponse.self, path: "account/password", body: ["new_password": password], auth: auth)
            guard sameSession(store, auth), result.changed, result.signInRequired else { throw CloudError.invalidResponse }
            created = nil
            return store.clearLocalSession()
        } catch {
            if (error as? CloudError)?.status == nil, sameSession(store, auth), !Task.isCancelled {
                errorMessage = "修改结果尚未确认。重新登录时请尝试刚设置的新密码。"
            } else { handle(error, store: store, auth: auth) }
            return false
        }
    }
    func changeUsername(_ store: CloudStore, username: String) async -> Bool {
        guard !busy, !store.previewMode, let auth = store.credentials, AccountFormValidation.username(username) else { return false }
        busy = true; defer { busy = false }
        do {
            let result = try await store.api.post(PasswordChangeResponse.self, path: "account/username",
                body: ["username": username.lowercased()], auth: auth)
            guard sameSession(store, auth), result.changed, result.signInRequired else { throw CloudError.invalidResponse }
            UserDefaults.standard.set(username.lowercased(), forKey: "cloud-v2-member")
            return store.clearLocalSession()
        } catch { handle(error, store: store, auth: auth); return false }
    }
    func revokeSession(_ store: CloudStore, session: AccountSession) async -> Bool {
        guard !busy, !store.previewMode, let auth = store.credentials, session.revokedAt == nil else { return false }
        busy = true; defer { busy = false }
        do {
            _ = try await store.api.post(CloudAcknowledgement.self, path: "sessions/\(CloudAPI.component(session.id))/revoke", body: [String: String](), auth: auth)
            guard sameSession(store, auth) else { return false }
            if session.id == store.credentials?.session.sessionId { return store.clearLocalSession() }
            await loadSessions(store)
            return true
        } catch { handle(error, store: store, auth: auth); return false }
    }
    func deleteSelf(_ store:CloudStore,password:String) async -> Bool {
        guard !busy,!store.previewMode,let auth=store.credentials,!password.isEmpty else { return false }
        guard !store.audio.running,!store.audio.recorder.recording,!store.audio.recorder.saving else {
            errorMessage = "请先结束通话并等待录音保存完成"; return false
        }
        busy=true;defer{busy=false}
        do {
            let result=try await store.api.post(AccountDeletionAcknowledgement.self,path:"account/delete",body:["password":password,"confirmation":"DELETE_MY_ACCOUNT"],auth:auth)
            guard sameSession(store,auth),result.permits(auth.owner) else { throw CloudError.invalidResponse }
            var localCleanupFailed=false
            do { try store.audio.recorder.eraseForDeletedAccount(auth.owner) } catch { localCleanupFailed=true }
            do { try await store.voicemail.eraseForDeletedAccount(auth) } catch { localCleanupFailed=true }
            do { try E2EKeyVault.eraseForDeletedAccount(auth.owner) } catch { localCleanupFailed=true }
            do { try QRPairingPendingStore.eraseForDeletedAccount(auth.owner) } catch { localCleanupFailed=true }
            guard sameSession(store,auth) else { return false }
            let cleared=store.clearLocalSession()
            if localCleanupFailed { store.errorMessage="服务端账号已注销，本机部分数据清理未完成。请解锁设备后清理本机数据；已导出或分享的副本需在接收位置删除。" }
            return cleared
        } catch {
            if (error as? CloudError)?.status == nil,sameSession(store,auth),!Task.isCancelled {
                errorMessage="注销结果尚未确认，请检查网络后重新登录核实；不要重复创建同名账号。"
            } else { handle(error,store:store,auth:auth) }
            return false
        }
    }
    private func sameSession(_ store: CloudStore, _ auth: SessionCredentials) -> Bool {
        store.credentials?.identity == auth.identity
    }
    private func handle(_ error: Error, store: CloudStore, auth: SessionCredentials) {
        guard sameSession(store, auth), !Task.isCancelled else { return }
        let failure = error as? CloudError
        if failure?.code == "reauthentication_required" { needsReauthentication = true }
        else if failure?.status == 401 {
            if store.clearLocalSession() { store.errorMessage = "会话已失效，请重新登录" }
        } else { errorMessage = error.userFacingDescription }
    }
}
