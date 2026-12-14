import Foundation
import Intents

enum SystemDialRequest {
    static let activityTypes = ["INStartCallIntent", "INStartAudioCallIntent"]
    static func number(from activity: NSUserActivity) -> String? {
        guard let intent = activity.interaction?.intent else { return nil }
        return number(from: intent)
    }
    static func number(from intent: INIntent) -> String? {
        let people: [INPerson]?
        switch intent {
        case let intent as INStartCallIntent: people = intent.contacts
        case let intent as INStartAudioCallIntent: people = intent.contacts
        default: return nil
        }
        guard let people, people.count == 1, let handle = people.first?.personHandle,
              handle.type == .phoneNumber || handle.type == .unknown else { return nil }
        return handle.value.flatMap(PhoneNumberText.dialable)
    }
    static func number(from url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "tel" {
            let raw = String(url.absoluteString.dropFirst(4))
            guard !raw.hasPrefix("//"), let decoded = raw.removingPercentEncoding else { return nil }
            return PhoneNumberText.dialable(decoded)
        }
        guard scheme == "voxora", url.host == "call", url.path.isEmpty,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.fragment == nil, let query = parts.queryItems,
              query.count == 1, query[0].name == "number", let value = query[0].value else { return nil }
        return PhoneNumberText.dialable(value)
    }
}

struct ExternalDialRequest {
    let peer: String
    let owner: SessionOwner?
    let receivedAt: Date
    var requiresConfirmation = false
}
