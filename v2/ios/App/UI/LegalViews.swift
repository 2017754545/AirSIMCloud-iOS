import SwiftUI

struct LegalCatalog: Decodable {
    let updated: String
    let `operator`: String
    let contact: String
    let localizations: [String: [LegalDocument]]
    static func load(bundle: Bundle = .main) -> LegalCatalog? {
        guard let url = bundle.url(forResource: "LegalContent", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
    func documents(locale: Locale = .current) -> [LegalDocument] {
        localizations[locale.language.languageCode?.identifier == "zh" ? "zh-Hans" : "en-US"] ?? []
    }
}
struct LegalDocument: Decodable, Identifiable {
    struct Paragraphs: Decodable { let title: String; let paragraphs: [String] }
    let id: String
    let title: String
    let sections: [Paragraphs]
}
struct LegalLinks: View {
    private let catalog = LegalCatalog.load()
    var body: some View {
        ForEach(catalog?.documents() ?? []) { document in
            NavigationLink(document.title) { LegalDocumentView(document: document) }
                .accessibilityIdentifier("legal.\(document.id)")
        }
        if catalog == nil {
            Text("法律声明暂不可用，请联系 zhong.hx@outlook.com")
        }
    }
}
struct LegalDocumentView: View {
    let document: LegalDocument
    var body: some View {
        NativeSettingsPage(title: document.title) {
            ForEach(Array(document.sections.enumerated()), id: \.offset) { _, section in
                Section(section.title) {
                    ForEach(Array(section.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph).font(.body).lineSpacing(5).textSelection(.enabled)
                    }
                }
            }
        }.navigationBarTitleDisplayMode(.inline).accessibilityIdentifier("legal.document.\(document.id)")
    }
}
