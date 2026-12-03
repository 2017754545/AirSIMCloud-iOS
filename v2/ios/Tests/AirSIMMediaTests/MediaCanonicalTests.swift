import XCTest
import CryptoKit
@testable import AirSIMMedia

final class MediaCanonicalTests: XCTestCase {
    func testProductionBindingMatchesIndependentNodeUnicodeAndSlashVectors() throws {
        let vectors: [(String, String, String, String, String)] = [
            ("ascii", "[\"ascii\",\"d\",\"g\",\"c\",1,\"l\",\"m\",1060000]", "fa76305a9cf0f0d3600920524d8a6c261765d734247e9c7c64cc21655c565c7a", "31c4eb3c9511ff55a8fad0d4b0ff341066452e807907558710a91103e9c13691", "9ec24251a3f8b1cc987847dfbcb91035ab5298600dd4b2fc0f411f51d998ec66"),
            ("a<&>/", "[\"a<&>/\",\"d\",\"g\",\"c\",1,\"l\",\"m\",1060000]", "b290a5149975dca8b31ecb80bb4e318e1e65ba03b041999633a555beb13a0fe3", "ba868b81ffed4fbb5bf39a12c6695e1bd6cadf1ee0721286785c923639bf9697", "1f703620608fc208de6c649becd9f5eb5b4a5ed6064734eeb35139eb30d09479"),
            ("a/b", "[\"a/b\",\"d\",\"g\",\"c\",1,\"l\",\"m\",1060000]", "1fa12a4a56bd2713a4af3e98218380a1039706746a20b8998915f7e969af552b", "2567dfe32fbac004ce7e75db6b7f5a58958920ba3e1fcd179c40e029391df32c", "eb8b335034b6fbbe50f45bd2ffa04b796580529551ffac7e5b500de125bba015"),
            ("quote\"back\\slash/", "[\"quote\\\"back\\\\slash/\",\"d\",\"g\",\"c\",1,\"l\",\"m\",1060000]", "608b303dfe09af7c609b2300000d78954bced6cb8ed62aebd0967e57bdec0adb", "4a8058cd8e3ef876e73214314fac7b0881e95a2ffb9963e8310999f9f8575eba", "56e229111fcab4aaf612e7f7ccaad2a243a1ef9e849c6f7064f729c6b6441588"),
            ("a\u{2028}b\u{2029}c", "[\"a\u{2028}b\u{2029}c\",\"d\",\"g\",\"c\",1,\"l\",\"m\",1060000]", "068423bf725164a3471756502a0d7daeef2171b4065a247758f253863a24a83b", "c900e661925f7922700e437bc77471ea95fe7a1476ae9f2b623270d521ebd864", "27844e7bdecb06f8ff7e4eb70cd169abfcf642fdeba4d79289252c7fbf1ed9a0"),
            ("literal\\u2028\\u2029", "[\"literal\\\\u2028\\\\u2029\",\"d\",\"g\",\"c\",1,\"l\",\"m\",1060000]", "dc0ef09ed5796e02d444a4801e7548a775e8d7eea3e1cb06f77b8a97e58b97b1", "151f205872e23aa142cd4362d76c7cbee23a9d3130c2a96f4e30df5d1146f353", "a512ed0a416fb3b47f54521ac94dc8057d7295dba914e0a7366f381705e54232"),
            ("中文😀/", "[\"中文😀/\",\"d\",\"g\",\"c\",1,\"l\",\"m\",1060000]", "8c0b617f1308c8ade1bff585a954f456426479d044a53743f135ba91ece08a09", "fb6c480cd684778cb3c43602646ed0263da7e297e0c76d451ab017f094d30d8f", "ca8a561e5f9c8b5958e1aa429c73801096303bd8555b1123ad23053a56f02723")
        ]
        XCTAssertEqual(vectors.count, 7)
        let pcm = Data((0..<320).map { UInt8($0 % 256) })
        for (account, canonical, context, uplink, downlink) in vectors {
            let binding = try MediaBinding(accountID: account, deviceID: "d", gatewayID: "g", callID: "c",
                generation: 1, actualLineID: "l", sessionID: "m", expiresAt: 1_060_000)
            XCTAssertEqual(String(decoding: try binding.encoded, as: UTF8.self), canonical, account)
            XCTAssertEqual(SHA256.hash(data: try binding.encoded).map { String(format: "%02x", $0) }.joined(), context, account)
            for (direction, expected) in [(MediaDirection.uplink, uplink), (.downlink, downlink)] {
                var sender = try MediaFrameCipher(rootKey: Data(repeating: 7, count: 32), binding: binding)
                var receiver = try MediaFrameCipher(rootKey: Data(repeating: 7, count: 32), binding: binding)
                let frame = try sender.seal(pcm, direction: direction, sequence: 1, timestamp: 160)
                XCTAssertEqual(SHA256.hash(data: frame).map { String(format: "%02x", $0) }.joined(), expected, account)
                XCTAssertEqual(try receiver.open(frame, direction: direction), pcm)
            }
        }
    }
}
