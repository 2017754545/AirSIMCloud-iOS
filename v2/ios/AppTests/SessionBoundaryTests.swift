import XCTest
import Synchronization
import CryptoKit
import VoxoraMedia
@testable import VoxoraCloudV2

@MainActor final class SessionBoundaryTests: XCTestCase {
    func testQualifiedLoginAcceptsSuccessfulResponseAndRejectsOtherTenant() async throws {
        for wrongTenant in [false, true] {
            let run = UUID().uuidString
            let requests = Mutex<[[String: String]]>([])
            SnapshotProtocol.install(run) { response in
                if response.request.url?.path.hasSuffix("session/login") == true {
                    let body = (try? JSONSerialization.jsonObject(with: response.bodyData())) as? [String: Any] ?? [:]
                    requests.withLock { $0.append(["account": body["account_id"] as? String ?? "", "principal": body["principal_id"] as? String ?? ""]) }
                    response.finish(object: ["access_token": "login-fixture-token", "session": ["session_id": "login-fixture-session",
                        "account_id": wrongTenant ? "another-tenant" : "tenant-a", "principal_id": "owner-a", "device_id": "iphone-a",
                        "absolute_expires_at": Date().timeIntervalSince1970 * 1000 + 3_600_000]], status: 201)
                } else { response.finish(object: ["messages": [], "events": [], "next_after": 0, "gateways": [], "calls": []]) }
            }
            defer { SnapshotProtocol.remove(run) }
            let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {})
            let store = CloudStore(loadSession: false, sessionCoordinator: coordinator,
                configuration: configuration(run, protocolClass: SnapshotProtocol.self))
            let success = await store.signIn(member: "tenant-a/owner-a", password: "fixture password", totp: "123456")
            XCTAssertEqual(success, !wrongTenant)
            XCTAssertEqual(requests.withLock { $0 }, [["account": "tenant-a", "principal": "owner-a"]])
            XCTAssertEqual(coordinator.credentials?.session.accountId, wrongTenant ? nil : "tenant-a")
            XCTAssertEqual(store.errorMessage == nil, !wrongTenant)
        }
    }
    private nonisolated static func fixtureTrust(_ owner:SessionOwner,_ gateway:String)throws -> E2ETrustRecord? {
        let local=P256.KeyAgreement.PrivateKey(),peer=P256.KeyAgreement.PrivateKey()
        let scope=try E2EScope(accountID:owner.accountId,principalID:owner.principalId,deviceID:owner.deviceId,gatewayID:gateway)
        return try E2ETrustRecord(scope:scope,localRole:.client,privateKey:local.rawRepresentation,peerPublicKey:peer.publicKey.x963Representation,
            localKeyID:E2EEnvelope.keyID(local.publicKey),peerKeyID:E2EEnvelope.keyID(peer.publicKey),epoch:1)
    }
    private func testTransport(api:CloudAPI)->CloudMediaTransport {CloudMediaTransport(api:api,keyProvider:Self.fixtureTrust)}
    private func testAudio(api:CloudAPI)->CloudAudioController {CloudAudioController(api:api,keyProvider:Self.fixtureTrust)}
    private let now = 1_800_000_000_000.0
    private func credential(_ token: String, account: String = "account-a", principal: String = "owner-a") -> SessionCredentials {
        SessionCredentials(accessToken: token, session: LoginSession(sessionId: "session-\(token)", accountId: account,
            principalId: principal, deviceId: "iphone-a", absoluteExpiresAt: now + 3_600_000),
            localSessionId: "login-\(token)", verifiedAt: now)
    }
    private func configuration(_ run: String, protocolClass: AnyClass) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [protocolClass]
        config.httpAdditionalHeaders = ["x-voxora-unit-test": run]
        return config
    }
    private func eventually(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return predicate()
    }
    func testNotificationReceiptUsesCurrentAccountAndAPNsTokenOnly() async throws {
        let run = UUID().uuidString
        let requests = Mutex<[Data]>([])
        SnapshotProtocol.install(run) { response in
            if response.request.url?.path.hasSuffix("devices/push") == true {
                requests.withLock { $0.append(response.bodyData()) }
                response.finish(object: ["device_id": "iphone-a", "preview_verified": true])
            } else { response.finish(object: ["messages": [], "events": [], "gateways": [], "calls": []]) }
        }
        defer { SnapshotProtocol.remove(run) }
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        try coordinator.restore(credential("receipt"))
        let store = CloudStore(loadSession: false, sessionCoordinator: coordinator,
            configuration: configuration(run, protocolClass: SnapshotProtocol.self))
        let runtime = CloudRuntime.makeForTesting()
        runtime.store = store; runtime.notificationToken = String(repeating: "ab", count: 32)
        let payload: [AnyHashable: Any] = ["event": "push.challenge", "account_id": "account-a", "device_id": "iphone-a",
            "proof_id": UUID().uuidString, "proof": String(repeating: "A", count: 43)]
        var wrong = payload; wrong["account_id"] = "account-b"
        let ignored = await runtime.confirmNotificationReceipt(wrong)
        XCTAssertTrue(ignored); XCTAssertTrue(requests.withLock { $0.isEmpty })
        let handled = await runtime.confirmNotificationReceipt(payload)
        XCTAssertTrue(handled)
        XCTAssertEqual(requests.withLock { $0.count }, 1)
        runtime.notificationToken = nil
        _ = await runtime.confirmNotificationReceipt(payload)
        XCTAssertEqual(requests.withLock { $0.count }, 1)
        runtime.store = nil
    }
    func testLateDialSubmissionCannotClearReplacementLoginCallOrRecording() async throws {
        for account in ["account-a", "account-b"] {
            let run = UUID().uuidString, gate = DialSubmissionGate()
            SnapshotProtocol.install(run) { gate.receive($0) }
            defer { gate.release(); SnapshotProtocol.remove(run) }
            let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
            try coordinator.restore(credential("old"))
            let store = CloudStore(loadSession: false, sessionCoordinator: coordinator,
                configuration: configuration(run, protocolClass: SnapshotProtocol.self))
            store.requestMicrophonePermission = { true }
            store.prepareCallAudio = {}
            store.beginSystemCall = { request in _ = await request.perform() }
            let line = LineDTO(lineId: "sim-1", slotIndex: 0, displayLabel: "SIM 1", carrierLabel: "",
                displayNumber: "", callCapable: true, smsCapable: true)
            let gateway = GatewayDTO(gatewayId: "g", kind: "u30air", online: true, capabilities: ["media"], lines: [line])
            let route = LineSelection(gateway: gateway, line: line)
            store.gateways = [gateway]
            let pending = Task { await store.dial(peer: "12345", route: route) }
            let began = await eventually { gate.pending }
            XCTAssertTrue(began)
            try coordinator.acceptLogin(credential("replacement", account: account))
            let replacement = PendingDial(id: UUID(), peer: "67890", route: route)
            store.pendingDial = replacement
            let call = CallDTO(gatewayId: "g", callId: "replacement-call", generation: 1, actualLineId: "sim-1",
                state: "active", peer: "67890", startedAt: 0)
            store.presentedCall = call
            store.audio.update(call: call, auth: coordinator.credentials, gateway: gateway)
            store.audio.startRecording()
            XCTAssertTrue(store.audio.recordingPending)
            gate.release()
            await pending.value
            XCTAssertEqual(store.pendingDial?.id, replacement.id, "A late rejected dial belongs only to its original login and operation")
            XCTAssertEqual(store.presentedCall?.id, call.id)
            XCTAssertTrue(store.audio.recordingPending, "The old request must not stop the replacement call's audio tools")
            XCTAssertNil(store.errorMessage)
            store.audio.endCall()
        }
    }
    func testLateSystemCallStartFailureDoesNotEnterFallbackForReplacementLogin() async throws {
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        try coordinator.restore(credential("old"))
        let store = CloudStore(loadSession: false, sessionCoordinator: coordinator)
        store.requestMicrophonePermission = { true }; store.prepareCallAudio = {}
        var completion: CheckedContinuation<Void, Error>?
        store.beginSystemCall = { _ in try await withCheckedThrowingContinuation { completion = $0 } }
        let line = LineDTO(lineId: "sim-1", slotIndex: 0, displayLabel: "SIM 1", carrierLabel: "",
            displayNumber: "", callCapable: true, smsCapable: true)
        let gateway = GatewayDTO(gatewayId: "g", kind: "u30air", online: true, capabilities: [], lines: [line])
        let route = LineSelection(gateway: gateway, line: line)
        store.gateways = [gateway]
        let pending = Task { await store.dial(peer: "12345", route: route) }
        let began = await eventually { completion != nil }
        XCTAssertTrue(began)
        try coordinator.acceptLogin(credential("replacement"))
        let replacement = PendingDial(id: UUID(), peer: "67890", route: route)
        store.pendingDial = replacement
        let reply = try XCTUnwrap(completion)
        reply.resume(throwing: URLError(.cancelled))
        await pending.value
        XCTAssertEqual(store.pendingDial?.id, replacement.id)
        XCTAssertNil(store.callInterfaceMessage, "A stale CallKit error cannot activate foreground audio for the replacement login")
        XCTAssertNil(store.errorMessage)
    }
    func testNewLoginStartsSnapshotWithoutWaitingForOldLogin() async throws {
        let run = UUID().uuidString, gate = SnapshotGate(holding: ["old"])
        SnapshotProtocol.install(run) { gate.receive($0) }
        defer { gate.releaseAll(); SnapshotProtocol.remove(run) }
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        try coordinator.restore(credential("old"))
        let store = CloudStore(loadSession: false, sessionCoordinator: coordinator,
            configuration: configuration(run, protocolClass: SnapshotProtocol.self))
        let old = Task { await store.refresh() }
        let began = await eventually { gate.count("old") == 3 }
        XCTAssertTrue(began)
        try coordinator.acceptLogin(credential("new"))
        let current = Task { await store.refresh() }
        let newBeganBeforeOldCompleted = await eventually { gate.count("new") == 3 }
        XCTAssertTrue(newBeganBeforeOldCompleted, "New MFA login must not join the old snapshot")
        gate.release("old")
        let oldResult = await old.value, newResult = await current.value
        XCTAssertFalse(oldResult)
        XCTAssertTrue(newResult)
        XCTAssertEqual(store.gateways.map(\.gatewayId), ["gateway-new"])
    }
    func testLateOldCompletionDoesNotClearNewSnapshotCoalescer() async throws {
        let run = UUID().uuidString, gate = SnapshotGate(holding: ["old", "new"])
        SnapshotProtocol.install(run) { gate.receive($0) }
        defer { gate.releaseAll(); SnapshotProtocol.remove(run) }
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        try coordinator.restore(credential("old"))
        let store = CloudStore(loadSession: false, sessionCoordinator: coordinator,
            configuration: configuration(run, protocolClass: SnapshotProtocol.self))
        let old = Task { await store.refresh() }
        let oldBegan = await eventually { gate.count("old") == 3 }
        XCTAssertTrue(oldBegan)
        try coordinator.acceptLogin(credential("new"))
        let current = Task { await store.refresh() }
        let newBegan = await eventually { gate.count("new") == 3 }
        XCTAssertTrue(newBegan)
        gate.release("old")
        _ = await old.value
        let duplicate = Task { await store.refresh() }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(gate.count("new"), 3, "New login callers must share its existing snapshot")
        gate.release("new")
        let first = await current.value, second = await duplicate.value
        XCTAssertTrue(first); XCTAssertTrue(second)
        XCTAssertEqual(store.gateways.map(\.gatewayId), ["gateway-new"])
    }
    func testSameOwnerMFAReplacementClosesOnlyExactOldMediaWithStableOperation() async throws {
        let run = UUID().uuidString, scenario = MediaBoundaryScenario()
        SessionStubProtocol.install(run) { scenario.reply($0) }
        defer { SessionStubProtocol.remove(run) }
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        let old = credential("old")
        try coordinator.restore(old)
        let api = CloudAPI(coordinator: coordinator, configuration: configuration(run, protocolClass: SessionStubProtocol.self))
        let transport = testTransport(api: api)
        let call = CallDTO(gatewayId: "gateway-a", callId: "exact-call", generation: 7, actualLineId: "sim-2",
                           state: "active", peer: "10086", startedAt: now, activeAt: now, endedAt: nil, terminalReason: nil)
        do { try await transport.start(call: call, auth: old, early: false, receive: { _ in }, failed: { _ in }) }
        catch { /* Start fails synthetically; its first stop response is deliberately lost. */ }
        let initial = try XCTUnwrap(scenario.stops.first)
        XCTAssertEqual(initial.auth, "Bearer old")
        try coordinator.acceptLogin(credential("new"))
        await transport.stop()
        let final = try XCTUnwrap(scenario.stops.last)
        XCTAssertEqual(final.auth, "Bearer new")
        XCTAssertEqual(final.operation, initial.operation)
        XCTAssertEqual(final.media, initial.media)
        XCTAssertEqual(final.gateway, "gateway-a")
        XCTAssertEqual(final.call, "exact-call")
        XCTAssertEqual(final.generation, 7)
        XCTAssertEqual(final.line, "sim-2")
        let count = scenario.stops.count
        await transport.stop()
        XCTAssertEqual(scenario.stops.count, count, "Confirmed cleanup must not be repeated")
        do {
            _ = try await api.post(CloudAcknowledgement.self, path: "commands", body: ["kind": "synthetic-command"], auth: old)
            XCTFail("Old normal commands must not inherit a new MFA login")
        } catch {}
        XCTAssertEqual(scenario.stops.count, count)
    }
    func testUnrelatedLoginNeverReceivesOldMediaCleanupOrBlocksItsOwnMediaStart() async throws {
        for sameAccount in [false, true] {
            let run = UUID().uuidString, scenario = MediaBoundaryScenario()
            SessionStubProtocol.install(run) { scenario.reply($0) }
            defer { SessionStubProtocol.remove(run) }
            let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
            let old = credential("old")
            try coordinator.restore(old)
            let api = CloudAPI(coordinator: coordinator, configuration: configuration(run, protocolClass: SessionStubProtocol.self))
            let transport = testTransport(api: api)
            var call = CallDTO(gatewayId: "gateway-a", callId: "old-call", generation: 1, actualLineId: "sim-1",
                              state: "active", peer: "10086", startedAt: now, activeAt: now, endedAt: nil, terminalReason: nil)
            do { try await transport.start(call: call, auth: old, early: false, receive: { _ in }, failed: { _ in }) } catch {}
            try coordinator.acceptLogin(credential("new", account: sameAccount ? "account-a" : "account-b", principal: "owner-b"))
            let current = try XCTUnwrap(coordinator.credentials)
            call.gatewayId = "gateway-b"; call.callId = "new-call"; call.generation = 2; call.actualLineId = "sim-2"
            do { try await transport.start(call: call, auth: current, early: false, receive: { _ in }, failed: { _ in }) } catch {}
            XCTAssertTrue(scenario.starts.contains("gateway-b"), "An unrelated stale lease must not block a new owner")
            XCTAssertFalse(scenario.stops.contains { $0.auth == "Bearer new" && $0.gateway == "gateway-a" })
        }
    }
    func testMediaCleanupCannotAuthorizeNormalCommandsOrDifferentDevice() async throws {
        let run = UUID().uuidString, requests = Mutex(0)
        SessionStubProtocol.install(run) { _ in
            requests.withLock { $0 += 1 }
            return .init(status: 200, body: Data(#"{"command_id":"cleanup","state":"completed"}"#.utf8))
        }
        defer { SessionStubProtocol.remove(run) }
        let old = credential("old")
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        try coordinator.restore(old)
        let api = CloudAPI(coordinator: coordinator, configuration: configuration(run, protocolClass: SessionStubProtocol.self))
        let call = CommandCall(callId: "exact-call", generation: 7, actualLineId: "sim-2")
        let normal = CommandRequest(commandId: "cleanup", operationId: "cleanup", gatewayId: "gateway-a", kind: "hangup",
                                    call: call, payload: ["session_id": "old-media"])
        do { _ = try await api.stopMedia(normal, owner: old.owner); XCTFail("Cleanup cannot execute a normal command") } catch {}
        let cleanup = CommandRequest(commandId: "cleanup", operationId: "cleanup", gatewayId: "gateway-a", kind: "stop_media",
                                     call: call, payload: ["session_id": "old-media"])
        let otherDevice = SessionOwner(accountId: old.session.accountId, principalId: old.session.principalId, deviceId: "another-iphone")
        do { _ = try await api.stopMedia(cleanup, owner: otherDevice); XCTFail("Different device must be denied") } catch {}
        XCTAssertEqual(requests.withLock { $0 }, 0)
    }
    func testWrongStopResultCannotReleaseLeaseForNextCall() async throws {
        let run = UUID().uuidString, requests = Mutex(0)
        SessionStubProtocol.install(run) { _ in
            requests.withLock { $0 += 1 }
            return .init(status: 200, body: Data(#"{"command_id":"another-stop","state":"completed"}"#.utf8))
        }
        defer { SessionStubProtocol.remove(run) }
        let old = credential("old")
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        try coordinator.restore(old)
        let api = CloudAPI(coordinator: coordinator, configuration: configuration(run, protocolClass: SessionStubProtocol.self))
        let cleanup = CommandRequest(commandId: "cleanup", operationId: "cleanup", gatewayId: "gateway-a", kind: "stop_media",
            call: CommandCall(callId: "exact-call", generation: 7, actualLineId: "sim-2"), payload: ["session_id": "old-media"])
        var refused = false
        do { _ = try await api.stopMedia(cleanup, owner: old.owner) } catch CloudError.invalidResponse { refused = true }
        XCTAssertTrue(refused)
        XCTAssertEqual(requests.withLock { $0 }, 1)
    }
    func testTerminalStopUsesFreshOperationForOnlyTheSameOldLease() async throws {
        for terminal in ["failed", "expired", "cancelled"] {
            let run = UUID().uuidString, scenario = MediaRecoveryScenario(terminal: terminal)
            SessionStubProtocol.install(run) { scenario.reply($0) }
            defer { SessionStubProtocol.remove(run) }
            let old = credential("old")
            let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
            try coordinator.restore(old)
            let transport = testTransport(api: CloudAPI(coordinator: coordinator,
                configuration: configuration(run, protocolClass: SessionStubProtocol.self)))
            var call = CallDTO(gatewayId: "gateway-a", callId: "old-call", generation: 7, actualLineId: "sim-2",
                state: "active", peer: "10086", startedAt: now, activeAt: now, endedAt: nil, terminalReason: nil)
            do { try await transport.start(call: call, auth: old, early: false, receive: { _ in }, failed: { _ in }) } catch {}
            await transport.stop()
            let stops = scenario.stops
            XCTAssertEqual(stops.count, 2)
            XCTAssertNotEqual(stops.first?.operation, stops.last?.operation)
            XCTAssertEqual(stops.first?.media, stops.last?.media)
            XCTAssertTrue(stops.allSatisfy { $0.gateway == "gateway-a" && $0.call == "old-call" && $0.generation == 7 && $0.line == "sim-2" })
            call.callId = "next-call"; call.generation = 8
            do { try await transport.start(call: call, auth: old, early: false, receive: { _ in }, failed: { _ in }) } catch {}
            XCTAssertEqual(scenario.starts, 2, "A definitive failed cleanup must not poison every future media start")
        }
    }
    func testAuthoritativeExactLeaseAbsenceAllowsRecoveryAfterRejectedStart() async throws {
        try await checkLeaseAbsence(status: 409, code: "media_lease_unavailable", permitsNextStart: true)
    }
    func testFailedMediaRetriesSameCallAndHangupCancelsRecovery() async throws {
        let run = UUID().uuidString, scenario = MediaRecoveryScenario(startFailureCode: "media_audio_capture_route_discovery")
        SessionStubProtocol.install(run) { scenario.reply($0) }
        defer { SessionStubProtocol.remove(run) }
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        let auth = credential("retry")
        try coordinator.restore(auth)
        let audio = testAudio(api: CloudAPI(coordinator: coordinator,
            configuration: configuration(run, protocolClass: SessionStubProtocol.self)))
        let call = CallDTO(gatewayId: "gateway-a", callId: "same-call", generation: 7, actualLineId: "sim-2",
            state: "active", peer: "", startedAt: now)
        let gateway = GatewayDTO(gatewayId: "gateway-a", kind: "android", online: true, capabilities: ["media"], lines: [])
        audio.setSystemAudio(true)
        audio.update(call: call, auth: auth, gateway: gateway)
        audio.startRecording()
        let retried = await eventually { scenario.starts >= 2 && audio.reconnectAttempts == 2 }
        XCTAssertTrue(retried)
        XCTAssertTrue(audio.recordingPending)
        XCTAssertTrue(scenario.stops.allSatisfy { $0.call == call.callId && $0.generation == 7 && $0.line == "sim-2" })
        audio.endCall()
        try await Task.sleep(for: .milliseconds(2200))
        XCTAssertEqual(scenario.starts, 2)
        XCTAssertFalse(audio.recordingSelected)
    }
    func testPermanentGatewayAudioRejectionDoesNotLoopOrReplacePairing() async throws {
        for code in ["media_key_unavailable", "media_audio_permission_denied", "gateway_identity_changed"] {
            let run = UUID().uuidString, scenario = MediaRecoveryScenario(startFailureCode: code)
            SessionStubProtocol.install(run) { scenario.reply($0) }
            defer { SessionStubProtocol.remove(run) }
            let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
            let auth = credential("permanent-" + code); try coordinator.restore(auth)
            let audio = testAudio(api: CloudAPI(coordinator: coordinator,
                configuration: configuration(run, protocolClass: SessionStubProtocol.self)))
            let call = CallDTO(gatewayId: "gateway-a", callId: "exact-call", generation: 7, actualLineId: "sim-2",
                state: "active", peer: "", startedAt: now)
            let gateway = GatewayDTO(gatewayId: "gateway-a", kind: "android", online: true, capabilities: ["media"], lines: [])
            audio.setSystemAudio(true); audio.update(call: call, auth: auth, gateway: gateway)
            let rejected = await eventually { scenario.starts == 1 && scenario.stops.count == 1 }
            XCTAssertTrue(rejected)
            try await Task.sleep(for: .milliseconds(1300))
            XCTAssertEqual(scenario.starts, 1)
            XCTAssertEqual(audio.reconnectAttempts, 0)
            XCTAssertFalse(audio.status.contains("自动重连"))
            XCTAssertEqual(coordinator.credentials?.owner, auth.owner)
            XCTAssertTrue(scenario.stops.allSatisfy { $0.call == call.callId && $0.generation == 7 && $0.line == "sim-2" })
            audio.endCall()
        }
    }
    func testMediaStartReturnsExactGatewayFailureBeforeOpeningAudio() async throws {
        let run = UUID().uuidString, scenario = MediaRecoveryScenario(startFailureCode: "media_audio_playback_create")
        SessionStubProtocol.install(run) { scenario.reply($0) }; defer { SessionStubProtocol.remove(run) }
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        let auth = credential("start-code"); try coordinator.restore(auth)
        let transport = testTransport(api: CloudAPI(coordinator: coordinator,
            configuration: configuration(run, protocolClass: SessionStubProtocol.self)))
        let call = CallDTO(gatewayId: "gateway-a", callId: "exact-call", generation: 7, actualLineId: "sim-2",
            state: "active", peer: "", startedAt: now)
        let opened = Mutex(false)
        do {
            try await transport.start(call: call, auth: auth, early: false, ready: { opened.withLock { $0 = true } },
                receive: { _ in }, failed: { _ in })
            XCTFail("A rejected gateway start must not succeed")
        } catch CloudMediaError.gatewayRejected(let code) {
            XCTAssertEqual(code, "media_audio_playback_create")
        }
        XCTAssertFalse(opened.withLock { $0 }); XCTAssertEqual(scenario.starts, 1)
        XCTAssertEqual(scenario.stops.count, 1)
    }
    func testAmbiguousOrUnrelatedErrorsKeepTheSameCleanupOperation() async throws {
        try await checkLeaseAbsence(status: 503, code: "media_lease_unavailable", permitsNextStart: false)
        try await checkLeaseAbsence(status: 409, code: "another_conflict", permitsNextStart: false)
    }
    func testLateFailedStartCannotStopAReplacementMediaLease() async throws {
        let run = UUID().uuidString, gate = MediaStartGate()
        SnapshotProtocol.install(run) { gate.receive($0) }
        defer { gate.releaseAll(); SnapshotProtocol.remove(run) }
        let old = credential("old")
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        try coordinator.restore(old)
        let transport = testTransport(api: CloudAPI(coordinator: coordinator,
            configuration: configuration(run, protocolClass: SnapshotProtocol.self)))
        let first = CallDTO(gatewayId: "gateway-a", callId: "old-call", generation: 7, actualLineId: "sim-1",
            state: "active", peer: "10086", startedAt: now, activeAt: now, endedAt: nil, terminalReason: nil)
        var next = first; next.callId = "new-call"; next.generation = 8; next.actualLineId = "sim-2"
        let oldStart = Task {
            do { try await transport.start(call: first, auth: old, early: false, receive: { _ in }, failed: { _ in }) } catch {}
        }
        let oldBegan = await eventually { gate.startCount == 1 }; XCTAssertTrue(oldBegan)
        await transport.stop()
        let newStart = Task {
            do { try await transport.start(call: next, auth: old, early: false, receive: { _ in }, failed: { _ in }) } catch {}
        }
        let newBegan = await eventually { gate.startCount == 2 }; XCTAssertTrue(newBegan)
        gate.release("old-call"); await oldStart.value
        XCTAssertEqual(gate.stoppedCalls, ["old-call"], "A late old failure must not close the new lease")
        gate.release("new-call"); await newStart.value
        XCTAssertEqual(gate.stoppedCalls, ["old-call", "new-call"])
    }
    private func checkLeaseAbsence(status: Int, code: String, permitsNextStart: Bool) async throws {
        let run = UUID().uuidString, scenario = MediaRecoveryScenario(failureStatus: status, failureCode: code)
        SessionStubProtocol.install(run) { scenario.reply($0) }
        defer { SessionStubProtocol.remove(run) }
        let old = credential("old")
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        try coordinator.restore(old)
        let transport = testTransport(api: CloudAPI(coordinator: coordinator,
            configuration: configuration(run, protocolClass: SessionStubProtocol.self)))
        var call = CallDTO(gatewayId: "gateway-a", callId: "old-call", generation: 7, actualLineId: "sim-2",
            state: "active", peer: "10086", startedAt: now, activeAt: now, endedAt: nil, terminalReason: nil)
        do { try await transport.start(call: call, auth: old, early: false, receive: { _ in }, failed: { _ in }) } catch {}
        call.callId = "next-call"; call.generation = 8
        do { try await transport.start(call: call, auth: old, early: false, receive: { _ in }, failed: { _ in }) } catch {}
        XCTAssertEqual(scenario.starts, permitsNextStart ? 2 : 1)
        if !permitsNextStart {
            XCTAssertEqual(scenario.stops.count, 2)
            XCTAssertEqual(scenario.stops.first?.operation, scenario.stops.last?.operation)
            XCTAssertEqual(scenario.stops.first?.media, scenario.stops.last?.media)
        }
    }
}

private final class MediaStartGate: @unchecked Sendable {
    private struct State { var pending: [String: SnapshotProtocol] = [:]; var starts = 0; var stops: [String] = [] }
    private let state = Mutex(State())
    var startCount: Int { state.withLock { $0.starts } }
    var stoppedCalls: [String] { state.withLock { $0.stops } }
    func receive(_ value: SnapshotProtocol) {
        let body = (try? JSONSerialization.jsonObject(with: SessionStubProtocol.body(value.request))) as? [String: Any] ?? [:]
        let call = (body["call"] as? [String: Any])?["call_id"] as? String ?? ""
        if body["kind"] as? String == "start_media" {
            state.withLock { $0.starts += 1; $0.pending[call] = value }
        } else {
            state.withLock { $0.stops.append(call) }
            value.finish(object: ["command_id": body["command_id"] as? String ?? "", "state": "completed"])
        }
    }
    func release(_ call: String) {
        state.withLock { $0.pending.removeValue(forKey: call) }?.finish(object: ["error": "fixture-late-start"], status: 503)
    }
    func releaseAll() { for call in state.withLock({ Array($0.pending.keys) }) { release(call) } }
}

private final class MediaRecoveryScenario: @unchecked Sendable {
    private struct State { var stops: [MediaBoundaryScenario.Stop] = []; var starts = 0 }
    private let state = Mutex(State())
    private let terminal: String?
    private let failureStatus: Int?
    private let failureCode: String
    private let startFailureCode: String
    init(terminal: String? = nil, failureStatus: Int? = nil, failureCode: String = "", startFailureCode: String = "media_start_failed") {
        self.terminal = terminal; self.failureStatus = failureStatus; self.failureCode = failureCode
        self.startFailureCode = startFailureCode
    }
    var stops: [MediaBoundaryScenario.Stop] { state.withLock { $0.stops } }
    var starts: Int { state.withLock { $0.starts } }
    func reply(_ request: URLRequest) -> SessionStubProtocol.Reply {
        let body = (try? JSONSerialization.jsonObject(with: SessionStubProtocol.body(request))) as? [String: Any] ?? [:]
        let operation = body["command_id"] as? String ?? request.url!.lastPathComponent
        let kind = body["kind"] as? String
        if kind == "start_media" { state.withLock { $0.starts += 1 } }
        if kind == "stop_media" {
            let call = body["call"] as? [String: Any] ?? [:], payload = body["payload"] as? [String: Any] ?? [:]
            let isFirstOperation = state.withLock { s in
                s.stops.append(.init(auth: request.value(forHTTPHeaderField: "Authorization") ?? "", operation: operation,
                    media: payload["session_id"] as? String ?? "", gateway: body["gateway_id"] as? String ?? "",
                    call: call["call_id"] as? String ?? "", line: call["actual_line_id"] as? String ?? "", generation: call["generation"] as? Int ?? 0))
                return s.stops.first?.operation == operation
            }
            if let failureStatus { return .init(status: failureStatus, body: try! JSONSerialization.data(withJSONObject: ["error": failureCode])) }
            return .init(status: 200, body: try! JSONSerialization.data(withJSONObject: ["command_id": operation,
                "state": isFirstOperation ? terminal ?? "completed" : "completed"]))
        }
        // Synthetic rejection: no socket and no carrier command is executed.
        return .init(status: 200, body: try! JSONSerialization.data(withJSONObject: ["command_id": operation, "state": "failed", "result_code": startFailureCode]))
    }
}

private final class MediaBoundaryScenario: @unchecked Sendable {
    struct Stop: Sendable {
        let auth, operation, media, gateway, call, line: String
        let generation: Int
    }
    private struct State { var stops: [Stop] = []; var starts: [String] = [] }
    private let state = Mutex(State())
    var stops: [Stop] { state.withLock { $0.stops } }
    var starts: [String] { state.withLock { $0.starts } }
    func reply(_ request: URLRequest) -> SessionStubProtocol.Reply {
        let body = (try? JSONSerialization.jsonObject(with: SessionStubProtocol.body(request))) as? [String: Any] ?? [:]
        let operation = body["command_id"] as? String ?? "fixture"
        if request.httpMethod == "POST", body["kind"] as? String == "start_media" {
            state.withLock { $0.starts.append(body["gateway_id"] as? String ?? "") }
        }
        if request.httpMethod == "POST", body["kind"] as? String == "stop_media" {
            let call = body["call"] as? [String: Any] ?? [:], payload = body["payload"] as? [String: Any] ?? [:]
            let record = Stop(auth: request.value(forHTTPHeaderField: "Authorization") ?? "", operation: operation,
                media: payload["session_id"] as? String ?? "", gateway: body["gateway_id"] as? String ?? "",
                call: call["call_id"] as? String ?? "", line: call["actual_line_id"] as? String ?? "", generation: call["generation"] as? Int ?? 0)
            state.withLock { $0.stops.append(record) }
            if record.auth == "Bearer old" { return .init(status: 503, body: Data(#"{"error":"fixture-lost-stop"}"#.utf8)) }
            return .init(status: 200, body: try! JSONSerialization.data(withJSONObject: ["command_id": operation, "state": "completed"]))
        }
        return .init(status: 200, body: try! JSONSerialization.data(withJSONObject: ["command_id": operation, "state": "failed"]))
    }
}

private final class DialSubmissionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SnapshotProtocol?
    var pending: Bool { lock.lock(); defer { lock.unlock() }; return request != nil }
    func receive(_ value: SnapshotProtocol) {
        guard value.request.httpMethod == "POST", value.request.url?.path == "/v2/commands" else {
            value.finish(object: ["error": "unexpected-dial-test-request"], status: 503); return
        }
        lock.lock(); request = value; lock.unlock()
    }
    func release() {
        lock.lock(); let value = request; request = nil; lock.unlock()
        value?.finish(object: ["error": "fixture-late-dial-response"], status: 503)
    }
}

private final class SnapshotGate: @unchecked Sendable {
    private struct State {
        var holding: Set<String>
        var pending: [String: [SnapshotProtocol]] = [:]
        var counts: [String: Int] = [:]
    }
    private let state: Mutex<State>
    init(holding: Set<String>) { state = Mutex(State(holding: holding)) }
    func count(_ owner: String) -> Int { state.withLock { $0.counts[owner] ?? 0 } }
    func receive(_ value: SnapshotProtocol) {
        let owner = (value.request.value(forHTTPHeaderField: "Authorization") ?? "").replacingOccurrences(of: "Bearer ", with: "")
        let held = state.withLock { s in
            s.counts[owner, default: 0] += 1
            if s.holding.contains(owner) { s.pending[owner, default: []].append(value); return true }
            return false
        }
        if !held { value.finish(owner: owner) }
    }
    func release(_ owner: String) {
        let values = state.withLock { s in s.holding.remove(owner); return s.pending.removeValue(forKey: owner) ?? [] }
        for value in values { value.finish(owner: owner) }
    }
    func releaseAll() {
        let owners = state.withLock { Array($0.pending.keys) }
        for owner in owners { release(owner) }
    }
}

private final class SnapshotProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (SnapshotProtocol) -> Void
    private static let handlers = Mutex<[String: Handler]>([:])
    private let terminal = Mutex(false)
    static func install(_ id: String, handler: @escaping Handler) { handlers.withLock { $0[id] = handler } }
    static func remove(_ id: String) { handlers.withLock { _ = $0.removeValue(forKey: id) } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handlers.withLock({ $0[request.value(forHTTPHeaderField: "x-voxora-unit-test") ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotLoadFromNetwork)); return
        }
        handler(self)
    }
    override func stopLoading() { terminal.withLock { $0 = true } }
    // URLSession may convert an HTTP body into a stream before URLProtocol receives it.
    // Read the actual submitted bytes instead of treating a missing httpBody as {}.
    func bodyData() -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var body = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            body.append(contentsOf: buffer.prefix(count))
        }
        return body
    }
    func finish(owner: String) {
        guard let url = request.url else { return }
        let object: [String: Any]
        if url.path.hasSuffix("gateways") {
            object = ["gateways": [["gateway_id": "gateway-"+owner, "kind": "android", "online": true, "capabilities": [], "lines": []]]]
        } else if url.path.hasSuffix("recent") { object = ["calls": []] }
        else { object = ["messages": []] }
        finish(object: object)
    }
    func finish(object: [String: Any], status: Int = 200) {
        guard terminal.withLock({ ended in if ended { return false }; ended = true; return true }), let url = request.url else { return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: object))
        client?.urlProtocolDidFinishLoading(self)
    }
}
