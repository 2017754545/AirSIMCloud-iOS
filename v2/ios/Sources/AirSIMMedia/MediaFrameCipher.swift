import Foundation
import CryptoKit

public enum MediaCipherError: Error, Equatable {
    case invalidBinding, invalidKey, invalidFrame, replay, nonceReuse, closed
}

/// Cryptographic binding shared with the Android and U30 gateway implementations.
public struct MediaBinding: Sendable {
    public let accountID, deviceID, gatewayID, callID, actualLineID, sessionID: String
    public let generation, expiresAt: Int64
    public init(accountID: String, deviceID: String, gatewayID: String, callID: String,
                generation: Int64, actualLineID: String, sessionID: String, expiresAt: Int64) throws {
        let identifiers = [accountID, deviceID, gatewayID, callID, actualLineID, sessionID]
        guard identifiers.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 && !$0.unicodeScalars.contains(where: {
            $0.value < 32 || (127...159).contains($0.value)
        }) }), generation > 0, generation <= 9_007_199_254_740_991,
            expiresAt > 0, expiresAt <= 9_007_199_254_740_991 else { throw MediaCipherError.invalidBinding }
        self.accountID = accountID; self.deviceID = deviceID; self.gatewayID = gatewayID; self.callID = callID
        self.generation = generation; self.actualLineID = actualLineID; self.sessionID = sessionID; self.expiresAt = expiresAt
    }
    var encoded: Data {
        get throws {
            try JSONSerialization.data(withJSONObject: [accountID, deviceID, gatewayID, callID,
                generation, actualLineID, sessionID, expiresAt], options: [.withoutEscapingSlashes])
        }
    }
}

public enum MediaDirection: UInt8, Sendable { case uplink = 1, downlink = 2 }

/// Own on a single actor/queue. Sending and receiving sequences survive socket reconnects.
/// The cipher must be discarded with the lease; a new lease always needs a new root key.
public struct MediaFrameCipher: Sendable {
    public static let pcmBytes = 320
    public static let frameBytes = 352
    private var context: Data
    private var uplinkKey: SymmetricKey?
    private var downlinkKey: SymmetricKey?
    private var transmitted: [UInt8: UInt32] = [:]
    private var received: [UInt8: UInt32] = [:]

    public init(rootKey: Data, binding: MediaBinding) throws {
        guard rootKey.count == 32 else { throw MediaCipherError.invalidKey }
        context = Data(SHA256.hash(data: try binding.encoded))
        let root = SymmetricKey(data: rootKey)
        uplinkKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: root, salt: context,
            info: Data("AIRSIM-MEDIA-V2/uplink".utf8), outputByteCount: 32)
        downlinkKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: root, salt: context,
            info: Data("AIRSIM-MEDIA-V2/downlink".utf8), outputByteCount: 32)
    }

    public mutating func seal(_ pcm: Data, direction: MediaDirection, sequence: UInt32, timestamp: UInt32) throws -> Data {
        let key = try key(for: direction)
        guard pcm.count == Self.pcmBytes else { throw MediaCipherError.invalidFrame }
        if let previous = transmitted[direction.rawValue], sequence <= previous { throw MediaCipherError.nonceReuse }
        var header = Data([0x41, 0x53, 0x4d, 0x32, direction.rawValue, 0])
        header.appendBE(sequence); header.appendBE(timestamp); header.appendBE(UInt16(20))
        let sealed = try AES.GCM.seal(pcm, using: key, nonce: nonce(direction, sequence), authenticating: header + context)
        transmitted[direction.rawValue] = sequence
        return header + sealed.ciphertext + sealed.tag
    }

    public mutating func open(_ frame: Data, direction: MediaDirection) throws -> Data {
        let key = try key(for: direction)
        guard frame.count == Self.frameBytes else { throw MediaCipherError.invalidFrame }
        let bytes = [UInt8](frame.prefix(16))
        guard Array(bytes.prefix(4)) == [0x41, 0x53, 0x4d, 0x32], bytes[4] == direction.rawValue,
              bytes[5] == 0, bytes[14] == 0, bytes[15] == 20 else { throw MediaCipherError.invalidFrame }
        let sequence = bytes[6..<10].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        if let previous = received[direction.rawValue], sequence <= previous { throw MediaCipherError.replay }
        let box = try AES.GCM.SealedBox(nonce: nonce(direction, sequence),
            ciphertext: frame.dropFirst(16).dropLast(16), tag: frame.suffix(16))
        let pcm = try AES.GCM.open(box, using: key, authenticating: Data(frame.prefix(16)) + context)
        // A forged frame cannot advance the replay window.
        received[direction.rawValue] = sequence
        return pcm
    }

    public mutating func close() {
        uplinkKey = nil; downlinkKey = nil
        context.resetBytes(in: context.startIndex..<context.endIndex)
        context.removeAll(); transmitted.removeAll(); received.removeAll()
    }
    private func key(for direction: MediaDirection) throws -> SymmetricKey {
        guard let value = direction == .uplink ? uplinkKey : downlinkKey else { throw MediaCipherError.closed }
        return value
    }
    private func nonce(_ direction: MediaDirection, _ sequence: UInt32) throws -> AES.GCM.Nonce {
        var bytes = Data(); bytes.appendBE(UInt32(direction.rawValue)); bytes.appendBE(UInt64(sequence))
        return try AES.GCM.Nonce(data: bytes)
    }
}

private extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ value: T) {
        var number = value.bigEndian
        Swift.withUnsafeBytes(of: &number) { append(contentsOf: $0) }
    }
}
