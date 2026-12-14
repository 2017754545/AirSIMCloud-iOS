import XCTest
@testable import AirSIMCloudV2

final class InterpretationTests: XCTestCase {
    @MainActor func testDirectionsKeepIndependentQueuesAndPreserveEverySentence() throws {
        let model = CloudInterpreter()
        model.enqueue("first remote", remote: true)
        model.enqueue("第二句", remote: false)
        model.enqueue("third remote", remote: true)
        let remote = try XCTUnwrap(model.remotePhrase), local = try XCTUnwrap(model.localPhrase)
        XCTAssertEqual(remote.text, "first remote"); XCTAssertEqual(local.text, "第二句")
        XCTAssertEqual(model.turns.map(\.phase), [.translating, .translating, .queued])
        model.translated("first result", phrase: remote)
        XCTAssertEqual(model.remotePhrase?.text, "third remote")
        XCTAssertEqual(model.localPhrase?.id, local.id)
        model.translated("second result", phrase: local)
        model.translated("third result", phrase: try XCTUnwrap(model.remotePhrase))
        XCTAssertNil(model.localPhrase); XCTAssertNil(model.remotePhrase)
        XCTAssertEqual(model.turns.map(\.translation), ["first result", "second result", "third result"])
        XCTAssertTrue(model.turns.allSatisfy { $0.phase == .ready && ($0.latency ?? -1) >= 0 })
    }
    @MainActor func testFailureRetryUsesNewIdentityAndIgnoresLateResponses() throws {
        let model = CloudInterpreter()
        model.enqueue("hello", remote: true)
        let old = try XCTUnwrap(model.remotePhrase)
        model.failed(old)
        XCTAssertEqual(model.turns.first?.phase, .failed)
        model.retry(old.id)
        let retry = try XCTUnwrap(model.remotePhrase)
        XCTAssertNotEqual(retry.id, old.id)
        model.translated("stale", phrase: old); model.failed(old)
        XCTAssertEqual(model.remotePhrase?.id, retry.id)
        XCTAssertEqual(model.turns.first?.phase, .translating)
        model.translated("你好", phrase: retry)
        XCTAssertEqual(model.turns.first?.translation, "你好")
    }
    @MainActor func testStopAndAccountClearCancelAllOutstandingWork() throws {
        let model = CloudInterpreter()
        model.translateTyped("你好"); model.translateTyped("请稍等")
        let pending = try XCTUnwrap(model.localPhrase)
        model.stop()
        XCTAssertTrue(model.turns.allSatisfy { $0.phase == .cancelled })
        model.translated("late", phrase: pending)
        XCTAssertTrue(model.turns.allSatisfy { $0.translation.isEmpty })
        model.setManualInput(true); model.clear()
        XCTAssertTrue(model.turns.isEmpty); XCTAssertFalse(model.manualInput)
        XCTAssertTrue(model.localText.isEmpty); XCTAssertTrue(model.localTranslation.isEmpty)
        model.translated("cross-account stale", phrase: pending)
        XCTAssertTrue(model.turns.isEmpty); XCTAssertTrue(model.localTranslation.isEmpty)
    }
    @MainActor func testQueueAndHistoryAreBoundedWithoutEvictingInFlightSentences() throws {
        let model = CloudInterpreter()
        for index in 0..<9 { model.translateTyped("句子 \(index)") }
        XCTAssertEqual(model.turns.filter { [.queued, .translating].contains($0.phase) }.count, 8)
        XCTAssertEqual(model.turns.last?.phase, .failed)
        while let phrase = model.localPhrase { model.translated("ok", phrase: phrase) }
        for index in 0..<100 {
            model.translateTyped("历史 \(index)")
            model.translated("result", phrase: try XCTUnwrap(model.localPhrase))
        }
        XCTAssertEqual(model.turns.count, 80)
        XCTAssertTrue(model.turns.allSatisfy { $0.phase == .ready })
        XCTAssertEqual(model.turns.last?.phrase.text, "历史 99")
    }
    @MainActor func testManualPreviewDoesNotSpeakOrReturnStaleTranslation() throws {
        let model = CloudInterpreter()
        var spoken: [String] = []
        model.onSpeak = { text, _ in spoken.append(text) }
        model.voiceEnabled = true; model.setManualInput(true)
        let id = try XCTUnwrap(model.translateTyped(" 请稍等 "))
        XCTAssertEqual(model.localPhrase?.text, "请稍等"); XCTAssertTrue(model.localPhrase?.typed == true)
        model.translated("Please wait", phrase: try XCTUnwrap(model.localPhrase))
        XCTAssertEqual(model.turns.first?.id, id)
        XCTAssertEqual(model.turns.first?.translation, "Please wait")
        XCTAssertTrue(spoken.isEmpty)
        XCTAssertNil(model.translateTyped(" \n "))
    }
    @MainActor func testToolsRevisionChangesAtAccountAndCallBoundaries() {
        let audio = CloudAudioController(api: CloudAPI())
        let before = audio.toolsRevision
        audio.endCall()
        XCTAssertNotEqual(before, audio.toolsRevision)
    }
    @MainActor func testNativePreviewSeedsAfterAccountBindingAndStillClearsAtOwnerChange() throws {
        let conversation = ScreenshotHost.makeStore(for: "interpretation-conversation")
        XCTAssertEqual(conversation.audio.interpreter.turns.count, 2)
        XCTAssertTrue(conversation.audio.interpreter.turns.allSatisfy { $0.phase == .ready })
        let auth = try XCTUnwrap(conversation.credentials)
        conversation.sessionCoordinator.usePreview(SessionCredentials(accessToken: "other-fixture",
            session: LoginSession(sessionId: "other", accountId: "other-tenant", principalId: "other-user",
                deviceId: "other-phone", absoluteExpiresAt: auth.session.absoluteExpiresAt), localSessionId: "other-session"))
        XCTAssertTrue(conversation.audio.interpreter.turns.isEmpty, "Preview fixtures must not bypass the real account-change barrier")
        XCTAssertEqual(ScreenshotHost.makeStore(for: "interpretation-pending").audio.interpreter.turns.first?.phase, .translating)
        XCTAssertEqual(ScreenshotHost.makeStore(for: "interpretation-error").audio.interpreter.turns.first?.phase, .failed)
        XCTAssertTrue(ScreenshotHost.makeStore(for: "interpretation-empty").audio.interpreter.turns.isEmpty)
    }
}
