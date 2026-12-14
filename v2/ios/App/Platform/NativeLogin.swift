import AuthenticationServices
import Foundation
import Observation
import UIKit
import SwiftUI

enum NativeLoginKind: String, Codable, Sendable, Identifiable {
    case passkey, apple
    var id: String { rawValue }
}
struct NativeEnrollmentRequest: Encodable, Sendable {
    let kind: NativeLoginKind
    let username, password: String
}
struct NativeLoginPolicy: Decodable, Sendable {
    var passkey = false
    var apple = false
    var passkeyRegistered: Bool? = nil
    var appleRegistered: Bool? = nil
}
struct NativeLoginOwner: Decodable, Sendable {
    let accountId, principalId, deviceId: String
    func permits(_ session: LoginSession) -> Bool {
        SessionOwner(accountId: accountId, principalId: principalId, deviceId: deviceId)
            == SessionOwner(accountId: session.accountId, principalId: session.principalId, deviceId: session.deviceId)
    }
}
struct NativeLoginChallenge: Decodable, Sendable {
    let operation, challenge, rpId, userHandle: String
    let ticket: String?
    let nonce: String?
    let owner: NativeLoginOwner
    let options: Options?
    struct Options: Decodable, Sendable {
        var allowCredentials: [Descriptor]? = nil
        var excludeCredentials: [Descriptor]? = nil
        struct Descriptor: Decodable, Sendable { let id: String }
    }
    func validate() throws {
        guard operation.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil,
              rpId == CloudAPI.baseURL.host,
              Data.fromBase64URL(challenge)?.count == 32,
              Data.fromBase64URL(userHandle)?.count == 32 else { throw CloudError.invalidResponse }
    }
}

// Dictionary keys deliberately preserve the WebAuthn wire spelling
// (clientDataJSON/rawId) rather than the API's ordinary snake_case strategy.
enum NativeLoginJSON: Encodable, Sendable {
    case string(String), object([String: NativeLoginJSON])
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self { case .string(let value): try container.encode(value)
        case .object(let value): try container.encode(value) }
    }
}
struct NativeLoginProof: Encodable, Sendable {
    let kind: NativeLoginKind
    let operation: String
    var ticket: String? = nil
    var identityToken: String? = nil
    var credential: [String: NativeLoginJSON]? = nil
}
struct NativeLoginRequest: Encodable, Sendable {
    let username, accountId, principalId: String?
    let device: LoginDevice
    let rememberDevice = true
    let kind: NativeLoginKind
    var operation: String? = nil
    var ticket: String? = nil
    var identityToken: String? = nil
    var credential: [String: NativeLoginJSON]? = nil
    init(login: LoginRequest, kind: NativeLoginKind, proof: NativeLoginProof? = nil) {
        username = login.username; accountId = login.accountId; principalId = login.principalId
        device = login.device; self.kind = kind; operation = proof?.operation
        ticket = proof?.ticket; identityToken = proof?.identityToken; credential = proof?.credential
    }
}
enum NativeLoginFailure: LocalizedError {
    case unavailable, cancelled, invalid
    var errorDescription: String? {
        switch self {
        case .unavailable: "暂时无法打开系统身份验证，请稍后重试。"
        case .cancelled: "已取消身份验证。"
        case .invalid: "系统身份验证未完成，请重新操作。"
        }
    }
}

@MainActor final class NativeLoginAuthorization: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<NativeLoginProof, Error>?
    private var controller: ASAuthorizationController?
    private var anchor: UIWindow?
    private var operation = ""
    private var ticket: String?
    func perform(_ challenge: NativeLoginChallenge, kind: NativeLoginKind, registration: Bool) async throws -> NativeLoginProof {
        guard continuation == nil else { throw NativeLoginFailure.unavailable }
        try challenge.validate()
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .filter({ $0.activationState == .foregroundActive }).flatMap(\.windows).first(where: \.isKeyWindow) else { throw NativeLoginFailure.unavailable }
        let request: ASAuthorizationRequest
        if kind == .apple {
            guard let nonce = challenge.nonce, nonce.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else { throw CloudError.invalidResponse }
            let apple = ASAuthorizationAppleIDProvider().createRequest()
            apple.nonce = nonce; apple.state = challenge.operation; apple.requestedScopes = []
            request = apple
        } else {
            guard let data = Data.fromBase64URL(challenge.challenge), let userID = Data.fromBase64URL(challenge.userHandle) else { throw CloudError.invalidResponse }
            let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: challenge.rpId)
            if registration {
                let registration = provider.createCredentialRegistrationRequest(challenge: data, name: "Voxora", userID: userID)
                registration.userVerificationPreference = .required
                request = registration
            } else {
                let assertion = provider.createCredentialAssertionRequest(challenge: data)
                assertion.userVerificationPreference = .required
                assertion.allowedCredentials = try (challenge.options?.allowCredentials ?? []).map {
                    guard let id = Data.fromBase64URL($0.id) else { throw CloudError.invalidResponse }
                    return ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: id)
                }
                request = assertion
            }
        }
        operation = challenge.operation; ticket = challenge.ticket; anchor = window
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [request])
            self.controller = controller; controller.delegate = self; controller.presentationContextProvider = self
            controller.performRequests()
        }
    }
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { anchor! }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard controller === self.controller else { return }
        let proof: NativeLoginProof
        switch authorization.credential {
        case let apple as ASAuthorizationAppleIDCredential:
            guard apple.state == operation, let token = apple.identityToken.flatMap({ String(data: $0, encoding: .utf8) }), !token.isEmpty else { finish(.failure(NativeLoginFailure.invalid)); return }
            proof = NativeLoginProof(kind: .apple, operation: operation, ticket: ticket, identityToken: token)
        case let key as ASAuthorizationPlatformPublicKeyCredentialRegistration:
            guard let attestation = key.rawAttestationObject else { finish(.failure(NativeLoginFailure.invalid)); return }
            proof = NativeLoginProof(kind: .passkey, operation: operation, ticket: ticket, credential: Self.credential(key.credentialID, response: ["clientDataJSON": .string(key.rawClientDataJSON.base64URL), "attestationObject": .string(attestation.base64URL)]))
        case let key as ASAuthorizationPlatformPublicKeyCredentialAssertion:
            proof = NativeLoginProof(kind: .passkey, operation: operation, ticket: ticket, credential: Self.credential(key.credentialID, response: ["clientDataJSON": .string(key.rawClientDataJSON.base64URL), "authenticatorData": .string(key.rawAuthenticatorData.base64URL), "signature": .string(key.signature.base64URL), "userHandle": .string(key.userID.base64URL)]))
        default: finish(.failure(NativeLoginFailure.invalid)); return
        }
        finish(.success(proof))
    }
    private static func credential(_ id: Data, response: [String: NativeLoginJSON]) -> [String: NativeLoginJSON] {
        ["id": .string(id.base64URL), "rawId": .string(id.base64URL), "type": .string("public-key"), "response": .object(response), "clientExtensionResults": .object([:])]
    }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        guard controller === self.controller else { return }
        finish(.failure((error as? ASAuthorizationError)?.code == .canceled ? NativeLoginFailure.cancelled : NativeLoginFailure.invalid))
    }
    private func finish(_ value: Result<NativeLoginProof, Error>) {
        let pending = continuation; continuation = nil; controller = nil; anchor = nil; operation = ""; ticket = nil
        pending?.resume(with: value)
    }
}
private extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    static func fromBase64URL(_ value: String) -> Data? {
        guard !value.isEmpty, value.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else { return nil }
        let padded = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + String(repeating: "=", count: (4 - value.count % 4) % 4)
        guard let decoded = Data(base64Encoded: padded), decoded.base64URL == value else { return nil }
        return decoded
    }
}


struct NativeLoginSettingsView: View {
    @Bindable var store: CloudStore
    @State private var policy: NativeLoginPolicy
    @State private var working = false
    @State private var message: String?
    @State private var authorization = NativeLoginAuthorization()
    @State private var removing: NativeLoginKind?
    @State private var enrolling: NativeLoginKind?
    @AppStorage("cloud-v2-member") private var member = ""
    init(store: CloudStore, initialPolicy: NativeLoginPolicy = NativeLoginPolicy()) {
        self.store = store; _policy = State(initialValue: initialPolicy)
    }
    var body: some View {
        NativeSettingsPage(title: "快捷登录") {
            Section {
                Text("首次设置时输入当前 Voxora 用户名和密码校验，随后完成系统身份验证。设置成功后即可使用绑定的方式登录。")
            }
            Section("通行密钥") {
                if policy.passkey {
                    Button(policy.passkeyRegistered == true ? "添加通行密钥" : "设置通行密钥") { enrolling = .passkey }
                    if policy.passkeyRegistered == true { Button("移除通行密钥登录", role: .destructive) { removing = .passkey } }
                } else { Text("此登录方式暂不可用").foregroundStyle(.secondary) }
                Text("由 iPhone 系统验证身份，私钥保存在你的密码管理器中。Voxora 不读取 Face ID 或指纹资料。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Apple 账号") {
                if policy.apple {
                    Button(policy.appleRegistered == true ? "重新核验 Apple 账号" : "绑定 Apple 账号", systemImage: "apple.logo") { enrolling = .apple }
                    if policy.appleRegistered == true { Button("解除 Apple 登录绑定", role: .destructive) { removing = .apple } }
                } else { Text("此登录方式暂不可用").foregroundStyle(.secondary) }
                Text("只绑定到当前 Voxora 账号，不按邮箱自动匹配其他账号或租户。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section { Text("移除会阻止今后使用该方式登录。已登录的设备可在「登录设备与会话」中单独撤销。").font(.footnote).foregroundStyle(.secondary) }
            if let message { Section { Text(message).foregroundStyle(.secondary) } }
        }.disabled(working).overlay { if working { ProgressView().padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
            .task(id: store.credentials?.authorizationIdentity) { if !store.previewMode { await load() } }
            .onChange(of: store.credentials?.identity) { _, _ in enrolling = nil }
            .sheet(item: $enrolling) { kind in
                NativeEnrollmentVerificationView(kind: kind, username: store.credentials?.session.loginName ?? member) { username, password in
                    try await enroll(kind, username: username, password: password)
                }
            }
            .confirmationDialog("移除此账号的快捷登录方式？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
                Button("确认移除", role: .destructive) { if let kind = removing { remove(kind) }; removing = nil }
                Button("取消", role: .cancel) { removing = nil }
            }
    }
    private func load() async {
        guard let auth = store.credentials else { return }
        do { let result = try await store.api.get(NativeLoginPolicy.self, path: "account/login-methods", auth: auth); guard store.credentials?.identity == auth.identity else { return }; policy = result }
        catch { message = error.userFacingDescription }
    }
    private func enroll(_ kind: NativeLoginKind, username: String, password: String) async throws {
        guard !store.previewMode, let auth = store.credentials else { throw CloudError.invalidResponse }
        message = nil
                let challenge = try await store.api.post(NativeLoginChallenge.self, path: "account/login-methods/options",
                    body: NativeEnrollmentRequest(kind: kind, username: username, password: password), auth: auth)
                guard challenge.owner.permits(auth.session), store.credentials?.identity == auth.identity else { throw CloudError.invalidResponse }
                let proof = try await authorization.perform(challenge, kind: kind, registration: true)
                guard store.credentials?.identity == auth.identity else { throw CloudError.invalidResponse }
                _ = try await store.api.post(CloudAcknowledgement.self, path: "account/login-methods/register", body: proof, auth: auth)
                guard store.credentials?.identity == auth.identity else { throw CloudError.invalidResponse }
                await load(); message = "设置成功，下次可使用此方式登录。"
    }
    private func remove(_ kind: NativeLoginKind) {
        guard !working, !store.previewMode, let auth = store.credentials else { return }
        working = true
        Task {
            defer { working = false }
            do { _ = try await store.api.post(CloudAcknowledgement.self, path: "account/login-methods/revoke", body: ["kind": kind.rawValue], auth: auth); await load(); message = "已移除此登录方式。" }
            catch { message = error.userFacingDescription }
        }
    }
}

struct NativeEnrollmentVerificationView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    let kind: NativeLoginKind
    @State var username: String
    @State private var password = ""
    @State private var working = false
    @State private var error: String?
    private enum Field: Hashable { case username, password }
    @FocusState private var focused: Field?
    @ScaledMetric(relativeTo: .body) private var inputSize: CGFloat = 16
    let verify: (String, String) async throws -> Void
    var body: some View {
        NavigationStack {
            NativeSettingsPage(title: "验证当前账号") {
                Section {
                    Text(kind == .passkey ? "验证后设置通行密钥" : "验证后绑定 Apple 账号").font(.subheadline)
                    FloatingLabelField(title: "用户名", hasText: !username.isEmpty, focused: focused == .username) {
                        TextField("", text: $username).textContentType(.username).font(.system(size: inputSize)).frame(minHeight: 44)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focused, equals: .username)
                            .submitLabel(.next).onSubmit { focused = .password }
                            .accessibilityLabel("用户名").accessibilityIdentifier("nativeBinding.username")
                    }.listRowSeparator(.hidden)
                    FloatingLabelField(title: "当前密码", hasText: !password.isEmpty, focused: focused == .password) {
                        SecureField("", text: $password).textContentType(.password).font(.system(size: inputSize)).frame(minHeight: 44)
                            .focused($focused, equals: .password).submitLabel(.done).onSubmit { focused = nil }
                            .accessibilityLabel("当前密码").accessibilityIdentifier("nativeBinding.password")
                    }.listRowSeparator(.hidden)
                } footer: { Text("只校验当前账号，验证后直接继续绑定。") }
                if let error { Section { Text(error).font(.footnote).foregroundStyle(p.negative).accessibilityIdentifier("nativeBinding.error") } }
                Section {
                    Button(working ? "正在验证…" : "验证并继续") {
                        focused = nil; working = true; error = nil
                        Task { @MainActor in
                            defer { password = ""; working = false }
                            do { try await verify(username.trimmingCharacters(in: .whitespacesAndNewlines), password); dismiss() }
                            catch NativeLoginFailure.cancelled { error = "已取消系统验证，可再次继续。" }
                            catch { self.error = error.userFacingDescription }
                        }
                    }.buttonStyle(PrimaryCloudButton()).disabled(working || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                        .accessibilityIdentifier("nativeBinding.continue")
                }.listRowBackground(Color.clear)
            }.toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { password = ""; dismiss() }.disabled(working) }
            }.safeAreaInset(edge: .bottom, spacing: 0) {
                if focused != nil {
                    HStack { Spacer(); Button("完成") { focused = nil }.accessibilityIdentifier("nativeBinding.dismissKeyboard") }
                        .padding(.horizontal, 20).frame(minHeight: 44).background(.bar)
                }
            }
        }.interactiveDismissDisabled(working).onDisappear { password = "" }
    }
}
