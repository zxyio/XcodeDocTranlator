import CryptoKit
import Foundation

struct CachedTranslation {
    let text: String
    let html: String?
}

actor TranslationCache {
    private let defaults = UserDefaults.standard
    private let entriesKey = "translationCache.entries.v5"
    private let htmlEntriesKey = "translationCache.htmlEntries.v5"
    private let orderKey = "translationCache.order.v5"
    private let maximumEntryCount = 60

    private var entries: [String: String]
    private var htmlEntries: [String: String]
    private var order: [String]

    init() {
        entries = defaults.dictionary(forKey: entriesKey) as? [String: String] ?? [:]
        htmlEntries = defaults.dictionary(forKey: htmlEntriesKey) as? [String: String] ?? [:]
        order = defaults.stringArray(forKey: orderKey) ?? []
    }

    func translation(for source: String) -> CachedTranslation? {
        let key = cacheKey(for: source)
        guard let value = entries[key] else { return nil }
        touch(key)
        persist()
        return CachedTranslation(text: value, html: htmlEntries[key])
    }

    func store(text: String, html: String?, for source: String) {
        let key = cacheKey(for: source)
        entries[key] = text
        htmlEntries[key] = html
        touch(key)

        while order.count > maximumEntryCount {
            let removed = order.removeFirst()
            entries.removeValue(forKey: removed)
            htmlEntries.removeValue(forKey: removed)
        }
        persist()
    }

    private func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    private func persist() {
        defaults.set(entries, forKey: entriesKey)
        defaults.set(htmlEntries, forKey: htmlEntriesKey)
        defaults.set(order, forKey: orderKey)
    }

    private func cacheKey(for source: String) -> String {
        SHA256.hash(data: Data(source.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
