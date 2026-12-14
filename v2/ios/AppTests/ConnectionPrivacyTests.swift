import XCTest
@testable import AirSIMCloudV2

final class ConnectionPrivacyTests: XCTestCase {
    func testConnectionErrorsDoNotExposeTheServiceAddress() {
        for address in ["https://voxora.bg5ipl.top/v2/profile?ticket=secret",
                        "wss://airsim.bg5ipl.top:18443/v2/client/socket",
                        "VOXORA.BG5IPL.TOP", "123.60.79.97:18083/v2/profile"] {
            XCTAssertEqual(ConnectionPrivacy.redact("连接失败：" + address), "连接失败：服务连接")
        }
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost,
            userInfo: [NSLocalizedDescriptionKey: "连接失败 https://voxora.bg5ipl.top/v2/profile"])
        XCTAssertEqual(error.userFacingDescription, "网络连接暂不可用，请检查网络后重试")
        XCTAssertFalse(CloudError.server("https://voxora.bg5ipl.top", 500).userFacingDescription.contains("bg5ipl"))
    }
    func testUnrelatedMessagesRemainIntact() {
        let text = "请先输入用户名；帮助链接 https://example.org/help"
        XCTAssertEqual(ConnectionPrivacy.redact(text), text)
        XCTAssertEqual(ConnectionPrivacy.redact(""), "")
    }
}
