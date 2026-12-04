import Foundation

struct SMSContent {
    struct Item {
        let range: NSRange
        let url: URL
        let code: String?
    }
    let text: String
    var items: [Item] {
        let source = text as NSString, whole = NSRange(location: 0, length: source.length)
        var result: [Item] = []
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: text, range: whole) {
                if let url = match.url, Self.webURL(url) { result.append(Item(range: match.range, url: url, code: nil)) }
            }
        }
        // Match only standalone digits near an explicit verification-code label.
        // Phone numbers, URL tokens, dates and unrelated amounts remain plain text.
        let pattern = #"(?i)(?:验证码|验证代码|校验码|动态码|一次性密码|verification\s+code|security\s+code|one[ -]time\s+(?:password|code)|\botp\b)[^\d\n]{0,48}(?<![A-Za-z0-9])([0-9]{4,8})(?![A-Za-z0-9])|(?<![A-Za-z0-9])([0-9]{4,8})(?![A-Za-z0-9])[^\d\n]{0,24}(?:是您的验证码|为您的验证码|is\s+your\s+(?:verification\s+code|security\s+code|code|otp))"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            for match in regex.matches(in: text, range: whole) {
                let range = match.range(at: match.range(at: 1).location == NSNotFound ? 2 : 1)
                guard !result.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) else { continue }
                let code = source.substring(with: range)
                if let url = URL(string: "voxora-code://copy/" + code) { result.append(Item(range: range, url: url, code: code)) }
            }
        }
        return result.sorted { $0.range.location < $1.range.location }
    }
    var codes: [String] { Array(Set(items.compactMap(\.code))).sorted() }
    static func webURL(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme?.lowercased() ?? "") && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }
    func copiedCode(for url: URL) -> String? { items.first { $0.url == url }?.code }
}
