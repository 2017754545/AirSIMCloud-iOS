import XCTest
@testable import AirSIMCloudV2

final class TestFlightEnvironmentTests: XCTestCase {
    func testHTTPAndBothSocketsUseTheSameIsolatedOrigin() throws {
        let beta = Bundle.main.object(forInfoDictionaryKey: "VoxoraDistribution") as? String == "testflight"
        XCTAssertEqual(CloudAPI.baseURL.port ?? 443, 443)
        XCTAssertEqual(CloudAPI.baseURL.host, beta ? "voxora.bg5ipl.top" : "airsim.bg5ipl.top")
        for path in ["client/socket", "media/socket"] {
            let url = try CloudAPI.socketEndpoint(path)
            XCTAssertEqual(url.scheme, "wss")
            XCTAssertEqual(url.host, CloudAPI.baseURL.host)
            XCTAssertEqual(url.port ?? 443, 443)
            XCTAssertEqual(url.path, "/v2/" + path)
        }
        let other = URL(string: beta ? "https://airsim.bg5ipl.top/v2/profile" : "https://airsim.bg5ipl.top:18443/v2/profile")!
        XCTAssertFalse(CloudAPI.trusted(other))
        XCTAssertTrue(CloudAPI.trusted(try CloudAPI.endpoint("profile")))
    }
}
