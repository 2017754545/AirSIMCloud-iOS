import Foundation
import Observation

enum LoginVerificationMode: String, Decodable, Sendable { case email, totp, password }
struct LoginVerificationPolicy: Decodable, Sendable { let verification: LoginVerificationMode; var nativeLogin: NativeLoginPolicy? = nil }
struct EmailLoginChallenge: Decodable, Sendable {
    let challenge: String
    let expiresAt, resendAfter: Double
}

@Observable @MainActor final class LoginVerification {
    private(set) var nativeLogin = NativeLoginPolicy()
    private(set) var mode: LoginVerificationMode?
    private(set) var challenge: String?
    private(set) var expiresAt = Date.distantPast
    private(set) var resendAt = Date.distantPast
    private(set) var sending = false
    var errorMessage: String?
    private var generation = 0
    private var policyGeneration = 0
    var codePrompt: String { mode == .email ? "邮箱验证码" : mode == .totp ? "六位验证器代码" : "验证码" }
    var canSubmit: Bool { mode == .password || mode == .totp || (mode == .email && challenge != nil && expiresAt > Date()) }
    #if DEBUG
    func usePreview(passwordOnly: Bool) {
        mode = passwordOnly ? .password : .totp
        nativeLogin = NativeLoginPolicy(passkey: passwordOnly, apple: passwordOnly)
    }
    #endif
    func invalidate() { generation += 1; challenge = nil; expiresAt = .distantPast }
    func load(_ api: CloudAPI) async {
        policyGeneration += 1; let request = policyGeneration
        mode = nil; nativeLogin = NativeLoginPolicy(); errorMessage = nil; invalidate()
        do {
            let policy = try await api.get(LoginVerificationPolicy.self, path: "session/policy")
            guard !Task.isCancelled, policyGeneration == request else { return }
            mode = policy.verification; nativeLogin = policy.nativeLogin ?? NativeLoginPolicy()
        } catch {
            guard !Task.isCancelled, policyGeneration == request else { return }
            errorMessage = "暂时无法读取验证方式，请检查连接后重试。"
        }
    }
    func send(_ api: CloudAPI, account: String? = nil, member: String, device: String? = nil, password: String) async {
        guard mode == .email, !sending, resendAt <= Date() else { return }
        invalidate(); let requestGeneration = generation
        sending = true; errorMessage = nil
        defer { sending = false }
        do {
            let request = try LoginRequest.make(account: account, member: member, device: device,
                password: password, totp: "", rememberDevice: false)
            let result = try await api.post(EmailLoginChallenge.self, path: "session/email-code", body: request)
            guard generation == requestGeneration, !Task.isCancelled else { return }
            guard result.challenge.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
                  result.expiresAt > Date().timeIntervalSince1970 * 1000,
                  result.resendAfter <= result.expiresAt else { throw CloudError.invalidResponse }
            challenge = result.challenge
            expiresAt = Date(timeIntervalSince1970: result.expiresAt / 1000)
            resendAt = Date(timeIntervalSince1970: result.resendAfter / 1000)
        } catch {
            guard generation == requestGeneration, !Task.isCancelled else { return }
            errorMessage = error.userFacingDescription
        }
    }
}
