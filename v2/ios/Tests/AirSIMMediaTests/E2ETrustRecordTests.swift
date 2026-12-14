import XCTest
import CryptoKit
@testable import AirSIMMedia

final class E2ETrustRecordTests:XCTestCase {
    func testIndependentGoGatewayAndCommandWireInteroperability()throws {
        guard #available(macOS 14,*)else{throw XCTSkip("HPKE requires macOS 14")}
        struct Fixture:Decodable {let testOnly:Bool;let at:Int64;let client,gateway:E2ETrustRecord;let media,command,sms:String}
        let file=try XCTUnwrap(Bundle.module.url(forResource:"e2ee-v1",withExtension:"json"))
        let fixture=try JSONDecoder().decode(Fixture.self,from:Data(contentsOf:file));XCTAssertTrue(fixture.testOnly)
        let message=try E2ESMS.decode(fixture.sms)
        XCTAssertEqual(try message.open(record:fixture.client,expected:message.metadata,now:fixture.at+30*86400000),"网关到 iPhone / SMS 互通")
        let media=try E2EMessage.decode(fixture.media)
        XCTAssertEqual(try media.open(record:fixture.gateway,purpose:.mediaKey,line:"line-a",operation:"call",instance:"session-a",generation:1,now:fixture.at),Data(repeating:7,count:32))
        let command=try E2EMessage.decode(fixture.command)
        let plain=try command.open(record:fixture.gateway,purpose:.sms,line:"line-a",operation:"command-a",instance:"command-a",generation:1,now:fixture.at)
        XCTAssertEqual(try JSONDecoder().decode([String:String].self,from:plain),["peer":"10010","text":"跨平台 SMS"])
    }
    private func pair()throws -> (E2ETrustRecord,E2ETrustRecord) {
        let client=P256.KeyAgreement.PrivateKey(),gateway=P256.KeyAgreement.PrivateKey()
        let scope=try E2EScope(accountID:"tenant",principalID:"owner",deviceID:"iphone",gatewayID:"gateway")
        return (try E2ETrustRecord(scope:scope,localRole:.client,privateKey:client.rawRepresentation,peerPublicKey:gateway.publicKey.x963Representation,
            localKeyID:E2EEnvelope.keyID(client.publicKey),peerKeyID:E2EEnvelope.keyID(gateway.publicKey),epoch:1),
            try E2ETrustRecord(scope:scope,localRole:.gateway,privateKey:gateway.rawRepresentation,peerPublicKey:client.publicKey.x963Representation,
            localKeyID:E2EEnvelope.keyID(gateway.publicKey),peerKeyID:E2EEnvelope.keyID(client.publicKey),epoch:1))
    }
    func testRecordScopeAndRoleCannotBeReassigned()throws {
        let (client,_)=try pair()
        let decoded=try JSONDecoder().decode(E2ETrustRecord.self,from:JSONEncoder().encode(client))
        XCTAssertNoThrow(try decoded.validate(expected:client.scope,role:.client))
        XCTAssertThrowsError(try decoded.validate(expected:client.scope,role:.gateway))
        let other=try E2EScope(accountID:"other",principalID:"owner",deviceID:"iphone",gatewayID:"gateway")
        XCTAssertThrowsError(try decoded.validate(expected:other,role:.client))
    }
    func testHybridSMSAuthenticatesMetadataAndAllowsReadingOldHistory()throws {
        guard #available(macOS 14,*)else{throw XCTSkip("HPKE requires macOS 14")}
        let (client,gateway)=try pair()
        let at:Int64=1796860000000
        let metadata=E2ESMSMetadata(accountID:"tenant",deviceID:"iphone",gatewayID:"gateway",lineID:"line",deliveryID:"message",direction:"incoming",peer:"service",occurredAt:at)
        let sealed=try E2ESMS.seal("测试短信 Hello",metadata:metadata,records:[gateway],now:at)
        let encoded=try sealed.encoded()
        XCTAssertFalse(encoded.contains("测试短信"))
        let decoded=try E2ESMS.decode(encoded)
        XCTAssertEqual(try decoded.open(record:client,expected:metadata,now:at+30*86400000),"测试短信 Hello")
        let other=E2ESMSMetadata(accountID:"tenant",deviceID:"iphone",gatewayID:"gateway",lineID:"other",deliveryID:"message",direction:"incoming",peer:"service",occurredAt:at)
        XCTAssertThrowsError(try decoded.open(record:client,expected:other,now:at))
        let rewritten=E2ESMS(version:1,metadata:other,payload:decoded.payload,recipients:decoded.recipients)
        XCTAssertThrowsError(try rewritten.open(record:client,expected:other,now:at))
        XCTAssertThrowsError(try E2ESMS.decode(encoded+"!"))
    }
    func testMediaKeyWrappingNeverSerializesItsPlaintextRoot()throws {
        guard #available(macOS 14,*)else{throw XCTSkip("HPKE requires macOS 14")}
        let (client,gateway)=try pair(),plain=Data(repeating:73,count:32)
        let message=try E2EMessage.seal(plain,record:client,purpose:.mediaKey,line:"line",operation:"call",instance:"session",generation:1,expires:1120000,now:1000000)
        let value=try message.encoded()
        XCTAssertFalse(value.contains(plain.base64EncodedString()))
        let decoded=try E2EMessage.decode(value)
        XCTAssertEqual(try decoded.open(record:gateway,purpose:.mediaKey,line:"line",operation:"call",instance:"session",generation:1,now:1000000),plain)
        XCTAssertThrowsError(try decoded.open(record:gateway,purpose:.mediaKey,line:"line",operation:"other-call",instance:"session",generation:1,now:1000000))
    }
}
