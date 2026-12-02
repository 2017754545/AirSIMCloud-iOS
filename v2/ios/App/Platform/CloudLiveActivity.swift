import Foundation
import Observation
@preconcurrency import ActivityKit

struct CloudActivityRecord: Sendable {
    let id: String
    let attributes: CloudCallActivityAttributes
}
@MainActor protocol CloudLiveActivityBackend: AnyObject {
    var enabled: Bool { get }
    var records: [CloudActivityRecord] { get }
    func request(_ snapshot: CloudActivitySnapshot) throws
    func update(_ id: String, snapshot: CloudActivitySnapshot) async
    func end(_ id: String) async
}
@MainActor private final class SystemCloudLiveActivityBackend: CloudLiveActivityBackend {
    var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
    var records: [CloudActivityRecord] {
        Activity<CloudCallActivityAttributes>.activities.map { .init(id: $0.id, attributes: $0.attributes) }
    }
    func request(_ snapshot: CloudActivitySnapshot) throws {
        _ = try Activity.request(attributes: snapshot.attributes,
            content: ActivityContent(state: snapshot.state, staleDate: snapshot.state.staleDate), pushType: nil)
    }
    func update(_ id: String, snapshot: CloudActivitySnapshot) async {
        guard let activity = Activity<CloudCallActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.update(ActivityContent(state: snapshot.state, staleDate: snapshot.state.staleDate))
    }
    func end(_ id: String) async {
        guard let activity = Activity<CloudCallActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.end(nil, dismissalPolicy: .immediate)
    }
}

@Observable @MainActor final class CloudLiveActivityController {
    private(set) var systemEnabled: Bool
    private(set) var status = "等待通话"
    @ObservationIgnored private let backend: any CloudLiveActivityBackend
    @ObservationIgnored private let performSystemRequests: Bool
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()
    init(backend: (any CloudLiveActivityBackend)? = nil, performSystemRequests: Bool = true) {
        let backend = backend ?? SystemCloudLiveActivityBackend()
        self.backend = backend; self.performSystemRequests = performSystemRequests
        systemEnabled = backend.enabled
    }
    func submit(_ snapshot: CloudActivitySnapshot?, foreground: Bool) {
        guard performSystemRequests else { return }
        systemEnabled = backend.enabled
        let desired = systemEnabled ? snapshot : nil
        let version = UUID(); revision = version
        let previous = work
        work = Task { [weak self] in
            await previous?.value
            guard let self, self.revision == version else { return }
            let records = self.backend.records
            for record in records where record.attributes != desired?.attributes {
                await self.backend.end(record.id)
                guard self.revision == version else { return }
            }
            guard let desired else {
                self.status = self.systemEnabled ? "等待通话" : "系统已关闭实时活动"
                return
            }
            if let existing = self.backend.records.first(where: { $0.attributes == desired.attributes }) {
                await self.backend.update(existing.id, snapshot: desired)
            } else {
                guard foreground else { self.status = "打开 App 后显示实时通话"; return }
                guard desired.state.staleDate > Date() else { self.status = "等待最新通话状态"; return }
                do { try self.backend.request(desired) }
                catch { self.status = "实时通话暂不可用，请检查系统设置"; return }
            }
            guard self.revision == version else { return }
            self.status = "实时通话已启用"
        }
    }
    func settled() async { await work?.value }
}

enum CloudActivityPresentation {
    static let enabledKey = "cloud-v2-live-activities"
    static let callerKey = "cloud-v2-lock-screen-caller"
    static func snapshot(call: CallDTO, owner: UUID, name: String, route: String, theme: String,
                         verifiedAt: Date, showCaller: Bool) -> CloudActivitySnapshot? {
        guard let phase = CloudCallPhase(rawValue: call.state), phase != .ended,
              call.generation > 0, !call.gatewayId.isEmpty, !call.callId.isEmpty, !call.actualLineId.isEmpty else { return nil }
        let identity = CloudCallIdentity(gatewayId: call.gatewayId, callId: call.callId,
            generation: call.generation, actualLineId: call.actualLineId)
        let activeAt = call.activeAt.flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
        return CloudActivitySnapshot(attributes: .init(owner: owner, call: identity), state: .init(
            phase: phase, displayName: showCaller ? String(name.prefix(64)) : "AirSIM 通话",
            route: String(route.prefix(64)), theme: CloudTheme(rawValue: theme)?.rawValue ?? "system",
            activeAt: activeAt, verifiedAt: verifiedAt))
    }
}
