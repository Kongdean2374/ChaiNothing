import Foundation

/// UI language follows iOS's app-specific language selection, not number/date region.
enum AppLanguage {
    static func isChinese(_ preferredLocalizations: [String]) -> Bool {
        guard let language = preferredLocalizations.first else { return true }
        return language.replacingOccurrences(of: "_", with: "-").lowercased().split(separator: "-").first == "zh"
    }

    static func text(_ traditional: String, _ english: String, bundle: Bundle = .main) -> String {
        let fallback = isChinese(bundle.preferredLocalizations) ? traditional : english
        // Static strings are in the native language resources. Dynamic strings
        // (e.g. achievement counts) retain an inline localized fallback.
        return bundle.localizedString(forKey: english, value: fallback, table: nil)
    }
}

func commerceText(_ zh: String, _ en: String) -> String {
    AppLanguage.text(zh, en)
}
