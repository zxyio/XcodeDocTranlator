import Foundation

struct TranslationTarget: Identifiable, Hashable {
    let id: String
    let localizedName: String
    let nativeName: String

    init(language: Locale.Language) {
        self.init(identifier: language.minimalIdentifier)
    }

    init(identifier: String) {
        id = Locale.Language(identifier: identifier).minimalIdentifier
        let normalized = id.replacingOccurrences(of: "_", with: "-").lowercased()
        if normalized == "zh" || normalized == "zh-hans" || normalized == "zh-cn" {
            localizedName = "简体中文"
            nativeName = "简体中文"
        } else if normalized == "zh-hant" || normalized == "zh-tw" {
            localizedName = "繁体中文"
            nativeName = "繁體中文"
        } else {
            localizedName = Locale(identifier: "zh-Hans")
                .localizedString(forIdentifier: id) ?? id
            nativeName = Locale(identifier: id)
                .localizedString(forIdentifier: id) ?? localizedName
        }
    }

    var menuLabel: String {
        localizedName == nativeName
            ? localizedName
            : "\(localizedName) · \(nativeName)"
    }

    static let fallback: [TranslationTarget] = [
        "zh-Hans", "zh-Hant", "ja", "ko", "fr", "de",
        "es", "it", "pt-BR", "ru", "ar"
    ].map(TranslationTarget.init(identifier:))

    static func sorted(_ targets: [TranslationTarget]) -> [TranslationTarget] {
        let priority = Dictionary(
            uniqueKeysWithValues: fallback.enumerated().map { ($0.element.id, $0.offset) }
        )
        return targets.sorted {
            let leftPriority = priority[$0.id] ?? Int.max
            let rightPriority = priority[$1.id] ?? Int.max
            if leftPriority != rightPriority {
                return leftPriority < rightPriority
            }
            return $0.localizedName.localizedStandardCompare($1.localizedName) == .orderedAscending
        }
    }
}
