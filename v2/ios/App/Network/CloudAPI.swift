import Foundation

struct SessionCredentials: Codable, Sendable {
    let accessToken: String
    let session: LoginSession
    var refreshToken: String? = nil
    var refreshExpiresAt: Double? = nil
    var refreshIdleExpiresAt: Double? = nil
    // Local-only identity survives a token rotation, never a new MFA login.
    var localSessionId: String? = nil
    var verifiedAt: Double? = nil
    var refreshAttempted: Bool? = nil
    var identity: String { localSessionId ?? accessToken }
    // A profile must be rechecked after server token rotation as well as login.
    var authorizationIdentity: [Data] { [Data(identity.utf8), Data(session.sessionId.utf8)] }
    var owner: SessionOwner { SessionOwner(accountId: session.accountId, principalId: session.principalId, deviceId: session.deviceId) }
}
struct SessionOwner: Equatable, Sendable {
    let accountId, principalId, deviceId: String
    static func == (left: Self, right: Self) -> Bool {
        left.accountId.utf8.elementsEqual(right.accountId.utf8)
            && left.principalId.utf8.elementsEqual(right.principalId.utf8)
            && left.deviceId.utf8.elementsEqual(right.deviceId.utf8)
    }
}
struct LoginSession: Codable, Sendable {
    let sessionId: String
    let accountId: String
    let principalId: String
    let deviceId: String
    let absoluteExpiresAt: Double
    var loginName: String? = nil
}
struct LoginRequest: Encodable, Sendable {
    let accountId: String?
    let principalId: String?
    let password: String
    let totp: String
    let device: LoginDevice
    var rememberDevice = false
    var username: String? = nil
    var emailCode: String? = nil
    var emailChallenge: String? = nil

    static func make(account: String?, member: String, device: String?, password: String,
                     totp: String, rememberDevice: Bool) throws -> Self {
        let member = member.trimmingCharacters(in: .whitespacesAndNewlines)
        let account = account?.trimmingCharacters(in: .whitespacesAndNewlines)
        let device = device?.trimmingCharacters(in: .whitespacesAndNewlines)
        func valid(_ value: String) -> Bool {
            !value.isEmpty && value.count <= 128 && !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        }
        guard valid(member), device.map(valid) ?? true else { throw CloudError.invalidLoginName }
        var accountID = account, principalID = account == nil ? nil : member, username: String? = account == nil ? member : nil
        if let account { guard valid(account) else { throw CloudError.invalidLoginName } }
        else if member.contains("/") {
            let parts = member.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, parts.allSatisfy(valid) else { throw CloudError.invalidLoginName }
            accountID = parts[0]; principalID = parts[1]; username = nil
        }
        return Self(accountId: accountID, principalId: principalID, password: password, totp: totp,
                    device: LoginDevice(deviceId: device, deviceLabel: "iPhone"),
                    rememberDevice: rememberDevice, username: username)
    }
    func permits(_ session: LoginSession) -> Bool {
        func exact(_ left: String, _ right: String) -> Bool { left.utf8.elementsEqual(right.utf8) }
        if let principalId {
            guard exact(session.principalId, principalId) else { return false }
        } else if let username {
            // A canonical public alias is returned only after both factors
            // were verified against its immutable tenant/principal binding.
            if let alias = session.loginName {
                guard AccountFormValidation.username(username), exact(alias, username.lowercased()) else { return false }
            } else if !exact(session.principalId, username) { return false }
        } else { return false }
        if let accountId, !exact(session.accountId, accountId) { return false }
        if let deviceID = device.deviceId, !exact(session.deviceId, deviceID) { return false }
        return true
    }
}
private struct RefreshRequest: Encodable, Sendable {
    let accountId, principalId, refreshToken: String
}
struct LoginDevice: Encodable, Sendable {
    let deviceId: String?
    let deviceLabel: String
    let platform = "ios"
}
struct GatewayDTO: Decodable, Sendable, Identifiable, Hashable {
    var id: String { gatewayId }
    var gatewayId: String
    var kind: String
    var online: Bool
    var capabilities: [String]
    var lines: [LineDTO]
    var displayName: String? = nil
    var lastSeenAt: Double? = nil
    var status: String? = nil
    var joinExpiresAt: Double? = nil
    var isPending: Bool { status == "pending" }
    func hasLiveJoinClaim(at date: Date = Date()) -> Bool {
        isPending && joinExpiresAt.map { $0.isFinite && $0 > date.timeIntervalSince1970 * 1000 } == true
    }
    var statusText: String {
        if isPending {
            if let expiry = joinExpiresAt, expiry <= Date().timeIntervalSince1970 * 1000 { return "加入码已过期" }
            return "待确认"
        }
        return online ? "在线" : "离线"
    }
    var name: String {
        let value = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? "设备名称未上报" : value
    }
    var deviceTypeName: String { kind == "u30air" ? "Linux 网关" : (kind == "android" ? "安卓网关" : "网关") }
}
enum GatewayJoinCode {
    static func normalize(_ value: String) -> String { value.filter { !$0.isWhitespace && $0 != "-" } }
    static func valid(_ value: String) -> Bool {
        let code = normalize(value)
        return code.utf8.count == 6 && code.allSatisfy { "0123456789".contains($0) }
    }
}
struct LineDTO: Decodable, Sendable, Identifiable, Hashable {
    var id: String { lineId }
    var lineId: String
    var slotIndex: Int
    var displayLabel: String
    var carrierLabel: String
    var displayNumber: String
    var callCapable: Bool
    var smsCapable: Bool
    var caption: String { displayNumber.isEmpty ? displayLabel : displayNumber }
    var numberText: String { displayNumber.isEmpty ? "号码未上报" : displayNumber }
    var carrierName: String { CarrierNames.chinese(carrierLabel) }
}

enum CarrierNames {
    static func chinese(_ name: String) -> String {
        let key = name.uppercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
        switch key {
        case "CMCC", "CHINAMOBILE", "46000", "46002", "46004", "46007", "46008", "46013": return "中国移动"
        case "CUCC", "CHINAUNICOM", "UNICOM", "46001", "46006", "46009", "46010": return "中国联通"
        case "CTCC", "CHINATELECOM", "TELECOM", "46003", "46005", "46011", "46012": return "中国电信"
        case "CBN", "CHINABROADNET", "CHINABROADCASTINGNETWORK", "46015": return "中国广电"
        default: return name
        }
    }
}
struct CallDTO: Decodable, Sendable, Identifiable, Hashable {
    var id: String { "\(gatewayId)/\(callId)/\(generation)/\(actualLineId)" }
    var gatewayId: String
    var callId: String
    var generation: Int
    var actualLineId: String
    var state: String
    var peer: String
    var startedAt: Double
    var activeAt: Double?
    var endedAt: Double?
    var terminalReason: String?
    var direction: String? = nil
    var handling: String? = nil
    var isVoicemail: Bool { handling == "voicemail" }
    var commandCall: CommandCall { .init(callId: callId, generation: generation, actualLineId: actualLineId) }
    func matchesDial(command: UUID, gateway: String?, line: String?) -> Bool {
        gatewayId == gateway && callId == command.uuidString.lowercased() && generation == 1 && actualLineId == line
    }
}
struct SMSDTO: Decodable, Sendable, Identifiable, Hashable {
    var id: String { "\(gatewayId)/\(deliveryId)" }
    var gatewayId: String
    var deliveryId: String
    var actualLineId: String
    var direction: String
    var peer: String
    var body: String
    var occurredAt: Double
    var receivedAt: Double? = nil
    var threadId: String { "\(gatewayId)/\(actualLineId)/\(peer)" }
}
struct GatewaysResponse: Decodable, Sendable { let gateways: [GatewayDTO] }
struct GatewayConfirmRequest: Encodable, Sendable { let code: String }
struct GatewayConfirmResponse: Decodable, Sendable { let gatewayId: String; let status: String }
struct GatewayRevokeResponse: Decodable, Sendable { let gatewayId: String; let status: String }
struct CallsResponse: Decodable, Sendable { let calls: [CallDTO] }
struct SMSResponse: Decodable, Sendable { let messages: [SMSDTO] }
struct CloudEventsResponse: Decodable, Sendable { let events: [CloudEventDTO]; let nextAfter: Int }
struct CloudEventResponse: Decodable, Sendable { let event: CloudEventDTO }
struct CloudEventDTO: Decodable, Sendable {
    var recordDeleted: Bool? = nil
    let eventId: String
    let gatewayId: String
    let event: String
    let sequence: Int
    let payload: Payload
    struct Payload: Decodable, Sendable {
        let callId: String?
        let generation: Int?
        let actualLineId: String?
        let deliveryId: String?
        var itemId: String? = nil
        var peer: String? = nil
        var body: String? = nil
        var direction: String? = nil
        var occurredAt: Double? = nil
    }
}
struct CloudAcknowledgement: Decodable, Sendable {}
struct CommandCall: Encodable, Sendable {
    let callId: String
    let generation: Int
    let actualLineId: String
}
struct CommandRequest: Encodable, Sendable {
    let commandId: String
    let operationId: String
    let gatewayId: String
    let kind: String
    var requestedLineId: String? = nil
    var call: CommandCall? = nil
    var payload: [String: String] = [:]
}
struct CommandResponse: Decodable, Sendable {
    let commandId: String
    let state: String
    let resultCode: String?
}
enum MediaStopOutcome: Sendable {
    case completed, leaseAbsent, pending, terminalFailure
}
private struct FailureResponse: Decodable { let error: String }
final class CloudRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let url = request.url, CloudAPI.trusted(url) else { completionHandler(nil); return }
        completionHandler(request)
    }
}
enum CloudError: LocalizedError {
    case server(String, Int)
    case invalidResponse
    case invalidLoginName
    var code: String? { if case .server(let code, _) = self { code } else { nil } }
    var status: Int? { if case .server(_, let status) = self { status } else { nil } }
    var errorDescription: String? {
        switch self {
        case .server(let code, let status):
            switch code {
            case "login_method_unavailable": return "此登录方式暂不可用，请使用账号密码。"
            case "credential_limit": return "已达到通行密钥数量上限，请先移除旧密钥。"

            case "invalid_credentials", "unauthorized", "invalid_refresh": return "登录信息无效或会话已过期，请重新登录"
            case "device_authorization_limit": return "保持登录的设备授权已达上限，请先在账号安全中撤销不再使用的会话"
            case "gateway_offline": return "该网关已离线，请检查网关连接"
            case "line_selection_required": return "请选择用于本次操作的 SIM 卡"
            case "requested_line_unavailable": return "所选 SIM 卡当前不可用"
            case "line_unavailable": return "网关当前没有可用于此操作的 SIM 卡线路"
            case "invalid_e2ee_envelope", "e2ee_required": return "端到端加密校验未通过，请在“我的—设备状态”中重新扫描网关二维码后再试"
            case "invalid_sms_body", "invalid_peer": return "短信内容或号码无效，请检查后重试"
            case "invalid_command", "invalid_command_expiry", "invalid_command_time": return "请求已过期或无效，请重试"
            case "command_conflict", "operation_conflict": return "请求重复提交，请稍后重试"
            case "gateway_not_found": return "该网关不存在或已被移除"
            case "gateway_media_unavailable", "gateway_early_media_unavailable": return "网关暂不支持通话音频"
            case "call_unavailable": return "通话已结束，请重新发起"
            case "voicemail_busy": return "网关正在处理语音留言，请稍后再试"
            case "invalid_dtmf": return "按键无效，请重试"
            case "invalid_media_state", "invalid_media_expiry": return "通话音频已过期，请重新接通"
            case "invalid_voicemail_request": return "语音留言请求无效，请重试"
            case "gateway_timeout": return "网关响应超时，请检查网关连接后重试"
            case "body_too_large", "invalid_body", "invalid_json": return "请求内容无效，请重试"
            case "permission_denied": return "当前账号没有此操作权限"
            case "client_update_required": return "请先更新 iPhone 上的 Voxora，再创建新用户"
            case "member_service_unavailable": return "新用户创建暂不可用，请稍后重试"
            case "independent_tenant_required": return "此历史账号需要先完成独立租户迁移，请联系项目运营者"
            case "join_code_invalid": return "加入码无效、已过期或已锁定，请在网关端重新获取"
            case "invalid_gateway_join": return "请输入网关显示的六位数字加入码"
            case "gateway_join_rate_limited", "gateway_join_limit": return "加入或确认次数较多，请稍后重试"
            case "gateway_busy": return "请先结束该网关的通话并等待当前操作完成，再移除网关"
            case "login_rate_limited", "email_rate_limited": return "尝试次数较多，请稍后重试"
            case "email_unavailable": return "验证码邮件暂时发送失败，请稍后重试"
            case "invalid_email": return "请输入有效的邮箱地址"
            case "invalid_login_name": return "用户名需为 3–32 位，以字母开头，可包含数字、点、下划线和短横线"
            case "login_name_unavailable": return "这个用户名暂不可用，请换一个"
            case "reauthentication_required": return "请先重新验证当前账号，再执行安全操作"
            case "account_verification_failed": return "用户名或密码不正确，请确认当前账号后重试"
            case "recent_login_required": return "请验证当前账号后继续"
            case "last_owner_protected": return "必须保留至少一位有效的账号所有者"
            case "deletion_owner_transfer_required": return "请先在成员管理中将管理权交给另一位有效成员，再注销本人账号"
            case "deletion_password_invalid": return "当前密码不正确，未执行账号注销"
            case "account_calls_active": return "账号仍有通话进行，请结束通话后再执行此操作"
            case "invalid_account_deletion": return "请核对账号注销确认信息"
            case "member_exists": return "这个成员 ID 已存在，请先检查成员列表"
            case "member_revoked": return "该成员已撤销，不能恢复或重复使用原 ID"
            case "member_limit": return "成员数量已达上限"
            case "invalid_password": return "新密码不符合要求，请使用至少 12 位且不超过 256 字节的密码"
            case "invalid_display_name": return "请输入有效的成员名称"
            case "invalid_role", "invalid_member_status": return "所选成员权限或状态无效"
            case "session_not_found": return "该登录会话已不可用，请刷新列表"
            default: return "操作未完成（\(status)），请稍后重试"
            }
        case .invalidResponse: return "云端响应无效，请稍后重试"
        case .invalidLoginName: return "请输入邀请方提供的用户名"
        }
    }
}

enum ConnectionPrivacy {
    static func redact(_ value: String) -> String {
        value.replacingOccurrences(of: #"(?i)(?:https?://|wss?://)?(?<![a-z0-9.-])(?:voxora\.bg5ipl\.top|airsim\.bg5ipl\.top|123\.60\.79\.97)(?![a-z0-9.-])(?::[0-9]+)?(?:/[^\s\"'<>，。；）)]*)?"#,
            with: "服务连接", options: .regularExpression)
    }
}
extension Error {
    var userFacingDescription: String {
        if (self as NSError).domain == NSURLErrorDomain {
            return "网络连接暂不可用，请检查网络后重试"
        }
        return ConnectionPrivacy.redact(localizedDescription)
    }
}

actor CloudAPI {
    // The signed TestFlight application must never use the existing V2 service.
    static let baseURL = URL(string: Bundle.main.object(forInfoDictionaryKey: "VoxoraDistribution") as? String == "testflight"
        ? "https://voxora.bg5ipl.top/v2/" : "https://airsim.bg5ipl.top/v2/")!
    static func trusted(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == baseURL.host && (url.port ?? 443) == (baseURL.port ?? 443)
            && url.user == nil && url.password == nil && url.path.hasPrefix("/v2/")
            && !url.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
    }
    static func endpoint(_ path: String) throws -> URL {
        guard !path.hasPrefix("/"), let url = URL(string: path, relativeTo: baseURL)?.absoluteURL, trusted(url) else {
            throw CloudError.invalidResponse
        }
        return url
    }
    static func component(_ identifier: String) -> String {
        identifier.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_"))) ?? ""
    }
    static func socketEndpoint(_ path: String) throws -> URL {
        let http = try endpoint(path)
        guard var parts = URLComponents(url: http, resolvingAgainstBaseURL: false) else { throw CloudError.invalidResponse }
        parts.scheme = "wss"
        guard let socket = parts.url else { throw CloudError.invalidResponse }
        return socket
    }
    private let session: URLSession
    private let coordinator: CloudSessionCoordinator?
    init(coordinator: CloudSessionCoordinator? = nil, configuration: URLSessionConfiguration? = nil) {
        self.coordinator = coordinator
        let config = configuration ?? URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.urlCache = nil
        config.httpShouldSetCookies = false
        session = URLSession(configuration: config, delegate: CloudRedirectPolicy(), delegateQueue: nil)
    }
    func credentials(for supplied: SessionCredentials) async throws -> SessionCredentials {
        if let coordinator { return try await coordinator.authorize(supplied) }
        return supplied
    }
    func refreshSession(_ old: SessionCredentials) async throws -> SessionCredentials {
        guard let token = old.refreshToken else { throw CloudSessionError.signInRequired }
        return try await post(SessionCredentials.self, path: "session/refresh", body: RefreshRequest(
            accountId: old.session.accountId, principalId: old.session.principalId, refreshToken: token))
    }
    // Cleanup of a discarded refresh result must not resolve to a newer login.
    func discardSession(_ auth: SessionCredentials) async {
        await Task.detached { [self] in
            _ = try? await request(CloudAcknowledgement.self, path: "session/logout", method: "POST",
                                  body: Data("{}".utf8), auth: auth, resolve: false)
        }.value
    }
    func eventAuthorizationEnded(_ auth: SessionCredentials) async {
        await coordinator?.eventAuthorizationEnded(auth)
    }
    // Explicit MFA can replace the login identity. Only exact stop_media cleanup
    // may use its current credentials, and only for the same member and device.
    func stopMedia(_ command: CommandRequest, owner: SessionOwner) async throws -> MediaStopOutcome {
        guard command.kind == "stop_media", command.call != nil,
              command.commandId == command.operationId, !command.commandId.isEmpty,
              Set(command.payload.keys) == ["session_id"], command.payload["session_id"]?.isEmpty == false,
              let coordinator else { throw CloudError.invalidResponse }
        var auth = try await coordinator.authorizeMediaStop(owner: owner)
        var result: CommandResponse
        do { result = try await post(CommandResponse.self, path: "commands", body: command, auth: auth) }
        catch CloudError.server("media_lease_unavailable", 409) {
            // The authenticated store found no lease for this exact device,
            // gateway, call generation, SIM and media session. This is distinct
            // from a missing command, timeout or an untrusted response.
            return .leaseAbsent
        }
        for _ in 0..<20 {
            guard result.commandId == command.commandId else { throw CloudError.invalidResponse }
            if result.state == "completed" { return .completed }
            if ["failed", "expired", "cancelled"].contains(result.state) { return .terminalFailure }
            try await Task.sleep(for: .milliseconds(250))
            auth = try await coordinator.authorizeMediaStop(owner: owner)
            result = try await get(CommandResponse.self, path: "commands/\(Self.component(command.commandId))", auth: auth)
        }
        return .pending
    }
    func get<T: Decodable & Sendable>(_ type: T.Type, path: String, auth: SessionCredentials? = nil) async throws -> T {
        try await request(type, path: path, method: "GET", body: nil, auth: auth)
    }
    func post<T: Decodable & Sendable, B: Encodable & Sendable>(_ type: T.Type, path: String, body: B, auth: SessionCredentials? = nil) async throws -> T {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try await request(type, path: path, method: "POST", body: encoder.encode(body), auth: auth)
    }
    func confirmGateway(_ code: String, auth: SessionCredentials) async throws -> GatewayConfirmResponse {
        try await post(GatewayConfirmResponse.self, path: "gateways/confirm",
                       body: GatewayConfirmRequest(code: code), auth: auth)
    }
    func confirmGateway(gatewayID: String, auth: SessionCredentials) async throws -> GatewayConfirmResponse {
        try await post(GatewayConfirmResponse.self, path: "gateways/confirm", body: ["gateway_id": gatewayID], auth: auth)
    }
    func revokeGateway(_ gatewayID: String, auth: SessionCredentials) async throws -> GatewayRevokeResponse {
        try await request(GatewayRevokeResponse.self, path: "gateways/\(Self.component(gatewayID))",
                          method: "DELETE", body: nil, auth: auth)
    }
    private func request<T: Decodable & Sendable>(_ type: T.Type, path: String, method: String, body: Data?, auth supplied: SessionCredentials?, resolve: Bool = true) async throws -> T {
        let auth: SessionCredentials?
        if let supplied, resolve { auth = try await credentials(for: supplied) } else { auth = supplied }
        let url = try Self.endpoint(path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let auth {
            request.setValue("Bearer \(auth.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue(auth.session.accountId, forHTTPHeaderField: "x-airsim-account-id")
            request.setValue(auth.session.principalId, forHTTPHeaderField: "x-airsim-principal-id")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, data.count <= 1_048_576,
              let responseURL = http.url, Self.trusted(responseURL) else { throw CloudError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let code = (try? JSONDecoder().decode(FailureResponse.self, from: data).error) ?? "request_failed"
            if resolve, http.statusCode == 401, code == "unauthorized", let auth {
                await coordinator?.rejected(auth)
            }
            throw CloudError.server(code, http.statusCode)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let decoded = try decoder.decode(type, from: data)
        if resolve, let auth { await coordinator?.authenticated(auth) }
        return decoded
    }
}
