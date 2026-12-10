import Foundation

enum PushApplication {
    static func environment(bundle: Bundle = .main) throws -> String {
        guard let value = bundle.object(forInfoDictionaryKey: "VOXORAPushEnvironment") as? String,
              ["sandbox", "production"].contains(value) else { throw CloudError.invalidResponse }
        return value
    }
    static func topic(kind: String, bundle: Bundle = .main) throws -> String {
        guard ["background", "voip"].contains(kind), let app = bundle.bundleIdentifier,
              ["com.starryxhs.airsim", "com.voxora.ios"].contains(app) else { throw CloudError.invalidResponse }
        return app + (kind == "voip" ? ".voip" : "")
    }
}
