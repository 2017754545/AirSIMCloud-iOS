import SwiftUI

struct SMSContentText: View {
    let text: String
    @State private var copied = false
    private var content: SMSContent { SMSContent(text: text) }
    private var attributed: AttributedString {
        var value = AttributedString(text)
        for item in content.items {
            if let range = Range(item.range, in: text), let converted = Range(range, in: value) {
                value[converted].link = item.url
                value[converted].underlineStyle = .single
            }
        }
        return value
    }
    var body: some View {
        Text(attributed)
            .environment(\.openURL, OpenURLAction { url in
                if let code = content.copiedCode(for: url) {
                    UIPasteboard.general.string = code
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    copied = true
                    return .handled
                }
                guard SMSContent.webURL(url) else { return .discarded }
                return .systemAction(url)
            })
            .sensoryFeedback(.success, trigger: copied)
            .accessibilityHint("轻点验证码可单独拷贝；轻点网址在浏览器打开")
    }
}
