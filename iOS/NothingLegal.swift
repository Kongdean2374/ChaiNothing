import SwiftUI

enum NothingLegalDocument: String, CaseIterable, Identifiable {
    case privacy, terms
    var id: String { rawValue }
    var title: String {
        switch self {
        case .privacy: return commerceText("隱私政策", "Privacy Policy")
        case .terms: return commerceText("使用條款", "Terms of Use")
        }
    }
    var onlineURL: URL {
        let lang = AppLanguage.isChinese(Bundle.main.preferredLocalizations) ? "zh-Hant" : "en"
        return URL(string: "https://github.com/Kongdean2374/ChaiNothing/blob/main/docs/" + lang + "/" + rawValue + ".md")!
    }
    func body(bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: rawValue, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else { return nil }
        return text
    }
}
struct NothingLegalView: View {
    let document: NothingLegalDocument
    var body: some View {
        NothingPage(title: document.title) {
            if let body = document.body() {
                Text(body.hasPrefix("# ") ? String(body.dropFirst(2)) : body).font(.subheadline).lineSpacing(5).textSelection(.enabled)
            } else {
                Text(commerceText("內建文件無法讀取，請開啟線上版本。", "The bundled document is unavailable. Open the online version."))
            }
            Link(destination: document.onlineURL) {
                Text(commerceText("線上版本", "Online version")).underline()
            }.font(.footnote).frame(minHeight: 44)
            if document == .terms {
                Link(destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!) {
                    Text(commerceText("Apple 標準使用授權", "Apple Standard EULA")).underline()
                }.font(.footnote).frame(minHeight: 44)
            }
        }
    }
}
