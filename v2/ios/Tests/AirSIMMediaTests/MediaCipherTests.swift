import XCTest
import CryptoKit
@testable import AirSIMMedia

final class MediaCipherTests: XCTestCase {
    private var pcm: Data { Data((0..<320).map { UInt8($0 % 256) }) }
    private func cipher(line: String = "l", session: String = "m") throws -> MediaFrameCipher {
        try MediaFrameCipher(rootKey: Data(repeating: 7, count: 32), binding: MediaBinding(
            accountID: "a", deviceID: "d", gatewayID: "g", callID: "c", generation: 1,
            actualLineID: line, sessionID: session, expiresAt: 1_060_000))
    }
    func testSharedNodeAndJavaVectorsForBothDirections() throws {
        let vectors: [(MediaDirection, String)] = [
            (.uplink, "d06f45c88b96c4be5df58b1caa175200b1d55b522934d387259d0aa6ad0217b9"),
            (.downlink, "d8f96d03a00536bf4549294c7cc81ac2d5995a29f53387cabbbacd150dc218d6")
        ]
        for (direction, expected) in vectors {
            var sender = try cipher(), receiver = try cipher()
            let frame = try sender.seal(pcm, direction: direction, sequence: 1, timestamp: 160)
            XCTAssertEqual(frame.count, 352)
            XCTAssertEqual(SHA256.hash(data: frame).map { String(format: "%02x", $0) }.joined(), expected)
            XCTAssertEqual(try receiver.open(frame, direction: direction), pcm)
        }
    }
    func testReplayAndNonceReuseAreRejected() throws {
        var sender = try cipher(), receiver = try cipher()
        let frame = try sender.seal(pcm, direction: .downlink, sequence: 1, timestamp: 160)
        _ = try receiver.open(frame, direction: .downlink)
        XCTAssertThrowsError(try receiver.open(frame, direction: .downlink))
        XCTAssertThrowsError(try sender.seal(pcm, direction: .downlink, sequence: 1, timestamp: 320))
        XCTAssertNoThrow(try sender.seal(pcm, direction: .uplink, sequence: 1, timestamp: 160))
    }
    func testForgedHighSequenceDoesNotAdvanceReceiveState() throws {
        var sender = try cipher(), receiver = try cipher()
        let valid = try sender.seal(pcm, direction: .downlink, sequence: 1, timestamp: 160)
        var forged = valid; forged[9] = 200
        XCTAssertThrowsError(try receiver.open(forged, direction: .downlink))
        XCTAssertEqual(try receiver.open(valid, direction: .downlink), pcm)
    }
    func testTamperingWrongDirectionAndDifferentSIMOrLeaseAreRejected() throws {
        var sender = try cipher(), receiver = try cipher(), otherSIM = try cipher(line: "other"), otherLease = try cipher(session: "new")
        let frame = try sender.seal(pcm, direction: .downlink, sequence: 1, timestamp: 160)
        var damaged = frame; damaged[20] ^= 1
        XCTAssertThrowsError(try receiver.open(damaged, direction: .downlink))
        XCTAssertThrowsError(try receiver.open(frame, direction: .uplink))
        XCTAssertThrowsError(try otherSIM.open(frame, direction: .downlink))
        XCTAssertThrowsError(try otherLease.open(frame, direction: .downlink))
        XCTAssertNoThrow(try receiver.open(frame, direction: .downlink))
    }
    func testClosedCipherAndInvalidPCMFail() throws {
        var value = try cipher()
        XCTAssertThrowsError(try value.seal(Data(repeating: 0, count: 319), direction: .uplink, sequence: 1, timestamp: 160))
        value.close()
        XCTAssertThrowsError(try value.seal(pcm, direction: .uplink, sequence: 1, timestamp: 160))
    }
}
