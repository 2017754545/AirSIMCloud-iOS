import XCTest
import CryptoKit
@testable import AirSIMMedia

final class QRPairingTests: XCTestCase {
    private let now: Int64 = 1_800_000_000_000
    func testIndependentPythonWireVectorMatchesCiphertextAndAllConfirmations() throws {
        let path=try XCTUnwrap(Bundle.module.url(forResource:"qr-pairing-v1",withExtension:"json"))
        let data=try Data(contentsOf:path),fixture=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        func bytes(_ key: String) throws -> Data {try XCTUnwrap(Data(base64Encoded:try XCTUnwrap(fixture[key] as? String)))}
        let offer=try QRPairingOffer(encoded:try XCTUnwrap(fixture["qr"] as? String),now:now)
        let raw=try JSONSerialization.data(withJSONObject:try XCTUnwrap(fixture["capsule"]))
        let expected=try JSONDecoder().decode(QRPairingCapsule.self,from:raw)
        let sealed=try QRPairing.seal(bytes("plaintext"),offer:offer,scope:expected.scope,clientPrivateKey:bytes("client_private"),nonce:expected.nonce,now:now)
        XCTAssertEqual(sealed.ciphertext,expected.ciphertext);XCTAssertEqual(sealed.clientPublicKey,expected.clientPublicKey)
        XCTAssertEqual(try offer.publicTranscript(),try bytes("transcript"))
        XCTAssertEqual(try QRPairing.aad(offer:offer,scope:expected.scope,clientPublicKey:expected.clientPublicKey),try bytes("aad"))
        XCTAssertEqual(try QRPairing.open(expected,offer:offer,gatewayPrivateKey:bytes("gateway_private"),now:now),try bytes("plaintext"))
        let macs=try XCTUnwrap(fixture["confirmations"] as? [String:String])
        for (stage,text) in macs {
            let mac=try QRPairing.decodeURL(text,size:32)
            try QRPairing.verifyConfirmation(mac,stage:stage,capsule:expected,offer:offer,localPrivateKey:bytes("gateway_private"),localRole:.gateway)
            try QRPairing.verifyConfirmation(mac,stage:stage,capsule:expected,offer:offer,localPrivateKey:bytes("client_private"),localRole:.client)
        }
    }
    private func fixture(gateway: P256.KeyAgreement.PrivateKey, secret: Data = Data(repeating: 42, count: 32)) throws -> QRPairingOffer {
        let fields=["voxora.qr.offer.v1",QRPairing.url(Data(repeating:0,count:16)),"gateway",gateway.publicKey.x963Representation.base64EncodedString(),
            QRPairing.url(secret),QRPairing.fingerprint(Data(repeating:7,count:32)),String(now+300000),"1","演示安卓网关","","","",""]
        return try QRPairingOffer(encoded:QRPairingOffer.prefix+QRPairing.url(QRPairing.fields(fields)),now:now)
    }
    func testBothEndpointsAgreeAndAllConfirmationStagesAreDistinct() throws {
        let gateway=P256.KeyAgreement.PrivateKey(),client=P256.KeyAgreement.PrivateKey(),offer=try fixture(gateway:gateway)
        let scope=try E2EScope(accountID:"tenant",principalID:"member",deviceID:"iphone",gatewayID:"gateway")
        let plain=Data("fixture-bootstrap-only".utf8)
        let capsule=try QRPairing.seal(plain,offer:offer,scope:scope,clientPrivateKey:client.rawRepresentation,nonce:Data(repeating:0,count:12),now:now)
        XCTAssertEqual(try QRPairing.open(capsule,offer:offer,gatewayPrivateKey:gateway.rawRepresentation,now:now),plain)
        var macs=Set<Data>()
        for stage in ["gateway-staged","client-persisted","gateway-ready"] {
            let mac=try QRPairing.confirmation(stage,capsule:capsule,offer:offer,localPrivateKey:gateway.rawRepresentation,localRole:.gateway)
            macs.insert(mac)
            try QRPairing.verifyConfirmation(mac,stage:stage,capsule:capsule,offer:offer,localPrivateKey:client.rawRepresentation,localRole:.client)
            var altered=mac;altered[0]^=1
            XCTAssertThrowsError(try QRPairing.verifyConfirmation(altered,stage:stage,capsule:capsule,offer:offer,localPrivateKey:client.rawRepresentation,localRole:.client))
        }
        XCTAssertEqual(macs.count,3)
        let publicOffer=try JSONEncoder().encode(offer.publicOffer)
        XCTAssertFalse(String(decoding:publicOffer,as:UTF8.self).contains(QRPairing.url(Data(repeating:42,count:32))))
        XCTAssertFalse(String(describing:offer).contains("voxora-pair:"))
    }
    func testCiphertextRejectsDifferentTenantMemberDeviceGatewaySecretAndEndpoint() throws {
        let gateway=P256.KeyAgreement.PrivateKey(),client=P256.KeyAgreement.PrivateKey(),other=P256.KeyAgreement.PrivateKey()
        let offer=try fixture(gateway:gateway),scope=try E2EScope(accountID:"tenant",principalID:"member",deviceID:"iphone",gatewayID:"gateway")
        let capsule=try QRPairing.seal(Data("fixture".utf8),offer:offer,scope:scope,clientPrivateKey:client.rawRepresentation,now:now)
        for dimension in 0..<4 {
            var fields=["tenant","member","iphone","gateway"];fields[dimension]="other"
            let wrong=try E2EScope(accountID:fields[0],principalID:fields[1],deviceID:fields[2],gatewayID:fields[3])
            let changed=QRPairingCapsule(scope:wrong,clientPublicKey:capsule.clientPublicKey,nonce:capsule.nonce,ciphertext:capsule.ciphertext)
            XCTAssertThrowsError(try QRPairing.open(changed,offer:offer,gatewayPrivateKey:gateway.rawRepresentation,now:now))
        }
        let wrongSecret=try fixture(gateway:gateway,secret:Data(repeating:43,count:32))
        XCTAssertThrowsError(try QRPairing.open(capsule,offer:wrongSecret,gatewayPrivateKey:gateway.rawRepresentation,now:now))
        XCTAssertThrowsError(try QRPairing.open(capsule,offer:offer,gatewayPrivateKey:other.rawRepresentation,now:now))
        XCTAssertThrowsError(try QRPairing.open(capsule,offer:offer,gatewayPrivateKey:gateway.rawRepresentation,now:now+300000))
        XCTAssertThrowsError(try QRPairing.seal(Data("reflection".utf8),offer:offer,scope:scope,clientPrivateKey:gateway.rawRepresentation,now:now))
        XCTAssertThrowsError(try offer.validate(now:now-1))
        XCTAssertThrowsError(try QRPairing.decodeURL("AAAA="))
        XCTAssertFalse(try offer.sameBootstrap(as:wrongSecret))
    }
}
