import SwiftUI
import Observation
import CryptoKit

struct PhoneLookupReply: Decodable, Sendable {
    let prefix: String?
    let found: Bool
    let location: PhoneLocation?
    let cachedAt: Double?
}
@Observable @MainActor final class PhoneLocationLookup {
    @ObservationIgnored private let query: @MainActor (String, SessionCredentials) async throws -> PhoneLookupReply
    private let api: CloudAPI
    private let coordinator: CloudSessionCoordinator
    private let defaults: UserDefaults?
    private var owner: SessionOwner?
    private(set) var identity = ""
    private(set) var enabled = false
    private var entries: [String: PhoneLocation] = [:]
    @ObservationIgnored private var misses: [String: Date] = [:]
    @ObservationIgnored private var pending: [String: Task<Void, Never>] = [:]
    init(api: CloudAPI, coordinator: CloudSessionCoordinator, defaults: UserDefaults?,
         query: (@MainActor (String, SessionCredentials) async throws -> PhoneLookupReply)? = nil) {
        self.api = api; self.coordinator = coordinator; self.defaults = defaults
        self.query = query ?? { prefix, auth in
            try await api.post(PhoneLookupReply.self, path:"phone-location", body:["prefix":prefix], auth:auth)
        }
    }
    private func preference(_ owner: SessionOwner) -> String {
        let data = try! JSONEncoder().encode([owner.accountId, owner.principalId, owner.deviceId])
        return "voxora.prefix-lookup.v1." + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    func bind(_ auth: SessionCredentials?) {
        let next = auth?.identity ?? ""
        guard identity != next else { return }
        pending.values.forEach { $0.cancel() }; pending = [:]; entries = [:]; misses = [:]
        identity = next; owner = auth?.owner
        enabled = owner.map { defaults?.object(forKey: preference($0)) == nil ? true : defaults!.bool(forKey: preference($0)) } ?? false
    }
    func setEnabled(_ value: Bool) {
        guard let owner else { return }
        defaults?.set(value, forKey: preference(owner)); enabled = value
        if !value { pending.values.forEach { $0.cancel() }; pending = [:]; entries = [:]; misses = [:] }
    }
    static func prefix(_ number: String) -> String? {
        PhoneLocationDirectory.mobile(number).map { String($0.prefix(7)) }
    }
    func label(_ number: String) -> String? {
        guard enabled, let prefix = Self.prefix(number) else { return nil }
        return entries[prefix]?.description
    }
    func load(_ number: String) async {
        misses = misses.filter { $0.value > Date() }
        if misses.count >= 256 { misses.removeAll() }
        guard pending.count < 32, enabled, let prefix = Self.prefix(number), entries[prefix] == nil,
              misses[prefix].map({ $0 <= Date() }) ?? true,
              let auth = coordinator.credentials, identity == auth.identity else { return }
        if let task = pending[prefix] { await task.value; return }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let reply = try await self.query(prefix,auth)
                guard !Task.isCancelled, self.enabled, self.identity == auth.identity,
                      self.coordinator.credentials?.identity == auth.identity else { return }
                if reply.found, reply.prefix == prefix, let location = reply.location, !location.description.isEmpty,
                   [location.province, location.city, location.carrier].allSatisfy({ $0.count <= 64 && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0.properties.generalCategory == .format }) }) {
                    if self.entries.count >= 256 { self.entries.removeAll() }
                    self.entries[prefix] = location
                } else { self.misses[prefix] = Date().addingTimeInterval(300) }
            } catch {
                if self.identity == auth.identity, !Task.isCancelled { self.misses[prefix] = Date().addingTimeInterval(60) }
            }
        }
        pending[prefix] = task; await task.value
        if identity == auth.identity { pending.removeValue(forKey: prefix) }
    }
}
private struct PhoneLookupEnvironmentKey: EnvironmentKey {
    static let defaultValue: PhoneLocationLookup? = nil
}
extension EnvironmentValues {
    var phoneLookup: PhoneLocationLookup? {
        get { self[PhoneLookupEnvironmentKey.self] }
        set { self[PhoneLookupEnvironmentKey.self] = newValue }
    }
}
struct PhoneLookupSettingsView: View {
    @Bindable var lookup: PhoneLocationLookup
    var body: some View {
        NativeSettingsPage(title: "号码归属地") {
            Section {
                Toggle("显示号码归属地", isOn: Binding(get: { lookup.enabled }, set: { lookup.setEnabled($0) }))
                    .accessibilityIdentifier("phone.lookup.enabled")
            } footer: { Text("关闭仅隐藏号码归属地，不影响拨号、来电、短信或联系人姓名。") }
            Section("查询与隐私") {
                Text("优先使用服务器已有的号段缓存。首次遇到未缓存的号段时，只查询前 7 位，不向查询服务发送完整号码、联系人姓名、短信、账号或你的设备地址。")
                Text("当前查询来源为聚合数据。缓存仅保留号段、省市和运营商等公共资料，不记录查询人；结果长期复用，不因打开页面重复请求外部服务。")
                Text("号段归属地不代表实时位置；携号转网后，显示的运营商也可能不准确。查询暂不可用时不影响通信。")
            }
        }
    }
}
