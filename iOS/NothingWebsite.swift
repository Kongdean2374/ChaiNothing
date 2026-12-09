import Foundation

enum NothingWebsite {
    static func url(for page: String = "", preferredLocalizations: [String] = Bundle.main.preferredLocalizations) -> URL {
        let languagePrefix = AppLanguage.isChinese(preferredLocalizations) ? "" : "en/"
        let path = page.isEmpty ? "" : page + "/"
        return URL(string: "https://nothing.chaihome.cc/" + languagePrefix + path)!
    }
}
