import Foundation
import CryptoKit

// The existing encrypted Actions secret is used only as high-entropy key material.
// The expired download address is never requested or printed.
do {
    guard CommandLine.arguments.count == 3,
          let secret = ProcessInfo.processInfo.environment["AIRSIM_SIGNED_ASSET_URL"],
          secret.utf8.count >= 128 else { throw CocoaError(.fileReadNoPermission) }
    let material = Data(("AirSIM signature verification v1\0" + secret.trimmingCharacters(in: .whitespacesAndNewlines)).utf8)
    let key = SymmetricKey(data: SHA256.hash(data: material))
    let encrypted = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
    guard encrypted.count <= 256 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
    let box = try ChaChaPoly.SealedBox(combined: encrypted)
    let plaintext = try ChaChaPoly.open(box, using: key)
    try plaintext.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
} catch {
    FileHandle.standardError.write(Data("Authenticated package decryption failed\n".utf8))
    exit(1)
}
