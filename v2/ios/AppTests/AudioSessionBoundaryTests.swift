import XCTest
@testable import AirSIMCloudV2

@MainActor final class AudioSessionBoundaryTests: XCTestCase {
    private func credential(_ token: String, login: String = "same-login", account: String = "a") -> SessionCredentials {
        SessionCredentials(accessToken: token, session: .init(sessionId: "session-" + token,
            accountId: account, principalId: "p", deviceId: "d",
            absoluteExpiresAt: Date().timeIntervalSince1970 * 1000 + 60_000), localSessionId: login)
    }
    func testOrdinaryCredentialRotationKeepsRecordingForTheSameCall() {
        let audio = CloudAudioController(api: CloudAPI())
        let gateway = GatewayDTO(gatewayId: "g", kind: "u30air", online: true, capabilities: ["media"], lines: [])
        let call = CallDTO(gatewayId: "g", callId: "call", generation: 1, actualLineId: "sim-1", state: "active", peer: "", startedAt: 0)
        audio.update(call: call, auth: credential("old"), gateway: gateway)
        audio.startRecording()
        XCTAssertTrue(audio.recordingPending)
        // A token refresh replaces server sessionId, but retains local login identity.
        audio.update(call: call, auth: credential("rotated"), gateway: gateway)
        XCTAssertTrue(audio.recordingSelected, "Ordinary renewal must not silently stop the user's recording")
        audio.endCall()
        XCTAssertFalse(audio.recordingSelected)
    }
    func testNewMFALoginAndDifferentOwnersCannotInheritRecording() {
        for replacement in [credential("new", login: "new-login"), credential("other", account: "b")] {
            let audio = CloudAudioController(api: CloudAPI())
            let gateway = GatewayDTO(gatewayId: "g", kind: "android", online: true, capabilities: ["media"], lines: [])
            let call = CallDTO(gatewayId: "g", callId: "call", generation: 1, actualLineId: "sim-1", state: "active", peer: "", startedAt: 0)
            audio.update(call: call, auth: credential("old"), gateway: gateway)
            audio.startRecording(); XCTAssertTrue(audio.recordingSelected)
            audio.update(call: call, auth: replacement, gateway: gateway)
            XCTAssertFalse(audio.recordingSelected)
            audio.endCall()
        }
    }
}
