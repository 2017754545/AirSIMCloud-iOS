import ActivityKit
import AirSIMDomain
import UIKit

@MainActor enum TaskLiveActivity {
    private static var queue: Task<Void, Never>?
    private static var epoch = UUID()
    static func clear() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        epoch = UUID()
        enqueue { for activity in Activity<VoxoraTaskActivity>.activities { await activity.end(nil, dismissalPolicy: .immediate) } }
    }
    static func set(_ kind: VoxoraTaskActivity.Kind, stage: VoxoraTaskActivity.Stage, startedAt: Date, percent: Int? = nil) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let generation = epoch
        let content = ActivityContent(state: VoxoraTaskActivity.ContentState(stage: stage, startedAt: startedAt, percent: percent), staleDate: .now.addingTimeInterval(90))
        enqueue {
            guard generation == epoch else { return }
            let existing = Activity<VoxoraTaskActivity>.activities.filter { $0.attributes.kind == kind }
            if stage == .completed || stage == .failed {
                for activity in existing { await activity.end(content, dismissalPolicy: .after(.now.addingTimeInterval(10))) }
            } else if let activity = existing.first {
                await activity.update(content)
            } else if stage == .active && ActivityAuthorizationInfo().areActivitiesEnabled && UIApplication.shared.applicationState == .active {
                // Live Activities are optional. A denied/failed request must
                // never interrupt audio, encrypted transfers or authentication.
                _ = try? Activity.request(attributes: VoxoraTaskActivity(kind: kind), content: content, pushType: nil)
            }
        }
    }
    private static func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let prior = queue
        queue = Task { await prior?.value; await work() }
    }
}
