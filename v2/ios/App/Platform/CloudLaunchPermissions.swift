import UIKit
@preconcurrency import AVFAudio
@preconcurrency import UserNotifications

@MainActor final class CloudLaunchPermissions {
    static let shared = CloudLaunchPermissions()
    private var requesting = false

    func requestIfNeeded() async {
        guard !requesting else { return }
        requesting = true
        defer { requesting = false }
        guard await waitForForeground() else { return }
        if AVAudioApplication.shared.recordPermission == .undetermined {
            _ = await AVAudioApplication.requestRecordPermission()
        }
        guard await waitForForeground() else { return }
        let center = UNUserNotificationCenter.current()
        let raw: Int = await withCheckedContinuation { continuation in
            center.getNotificationSettings { @Sendable settings in
                continuation.resume(returning: settings.authorizationStatus.rawValue)
            }
        }
        if UNAuthorizationStatus(rawValue: raw) == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        if await waitForForeground() {
            #if !targetEnvironment(simulator)
            UIApplication.shared.registerForRemoteNotifications()
            #endif
        }
    }

    private func waitForForeground() async -> Bool {
        while UIApplication.shared.applicationState != .active {
            do { try await Task.sleep(for: .milliseconds(100)) }
            catch { return false }
        }
        return !Task.isCancelled
    }
}
