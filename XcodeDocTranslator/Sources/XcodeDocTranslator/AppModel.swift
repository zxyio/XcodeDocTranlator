import AppKit
import Foundation
import Translation
import XcodeDocTranslatorCore

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case welcome
        case reading
        case translating
        case completed
        case failed(String)
    }

    @Published private(set) var phase: Phase = .welcome
    @Published private(set) var documentTitle = "Xcode 文档翻译器"
    @Published private(set) var originalText = ""
    @Published private(set) var translatedText = ""
    @Published private(set) var originalHTML: String?
    @Published private(set) var translatedHTML: String?
    @Published private(set) var documentBaseURL: URL?
    @Published private(set) var progress = 0.0
    @Published private(set) var usedClipboardFallback = false
    @Published private(set) var targetLanguages = TranslationTarget.fallback
    @Published private(set) var targetLanguageIdentifier: String
    @Published private(set) var isLoadingTargetLanguages = true
    @Published var showsOriginal = false
    @Published var translationConfiguration: TranslationSession.Configuration?

    var onPresent: (() -> Void)?

    private let reader = AccessibilityReader()
    private let cache = TranslationCache()
    private var requestID = UUID()
    private var capturedSource = ""
    private var cacheSource = ""

    init() {
        let storedTarget = UserDefaults.standard.string(
            forKey: "translation.targetLanguage.v1"
        )
        targetLanguageIdentifier = storedTarget ?? "zh-Hans"

        Task {
            await loadSupportedTargetLanguages()
        }
    }

    var isBusy: Bool {
        phase == .reading || phase == .translating
    }

    var hasRichDocument: Bool {
        originalHTML != nil
    }

    var selectedTargetLanguage: TranslationTarget {
        targetLanguages.first { $0.id == targetLanguageIdentifier }
            ?? TranslationTarget(identifier: targetLanguageIdentifier)
    }

    var statusText: String {
        switch phase {
        case .welcome:
            return "打开 Xcode 文档后，按 ⌥⌘T"
        case .reading:
            return "正在读取 Xcode 文档…"
        case .translating:
            return "正在生成开发者语境译文…"
        case .completed:
            return "翻译完成 · API 与代码标识符已保护"
        case .failed:
            return "暂时无法翻译"
        }
    }

    func translateCurrentDocumentation() {
        guard !isBusy else { return }
        let currentRequestID = UUID()
        requestID = currentRequestID
        phase = .reading
        progress = 0

        Task {
            do {
                let capture = try await reader.captureCurrentDocumentation()
                guard requestID == currentRequestID else { return }

                documentTitle = capture.title
                originalText = capture.text
                translatedText = ""
                originalHTML = capture.html
                translatedHTML = nil
                documentBaseURL = capture.baseURL
                usedClipboardFallback = capture.usedClipboardFallback
                capturedSource = capture.html ?? capture.text
                onPresent?()

                await useCacheOrBeginTranslation(requestID: currentRequestID)
            } catch {
                guard requestID == currentRequestID else { return }
                phase = .failed(error.localizedDescription)
                onPresent?()
            }
        }
    }

    func selectTargetLanguage(_ identifier: String) {
        let normalizedIdentifier = Locale.Language(
            identifier: identifier
        ).minimalIdentifier
        guard normalizedIdentifier != targetLanguageIdentifier,
              targetLanguages.contains(where: { $0.id == normalizedIdentifier }),
              !isBusy else {
            return
        }

        targetLanguageIdentifier = normalizedIdentifier
        UserDefaults.standard.set(
            normalizedIdentifier,
            forKey: "translation.targetLanguage.v1"
        )
        translationConfiguration = nil
        translatedText = ""
        translatedHTML = nil
        progress = 0
        showsOriginal = false

        guard !capturedSource.isEmpty else { return }
        let currentRequestID = UUID()
        requestID = currentRequestID
        phase = .translating
        Task {
            await useCacheOrBeginTranslation(requestID: currentRequestID)
        }
    }

    func performTranslation(using session: TranslationSession) async {
        guard phase == .translating else { return }
        let activeRequestID = requestID
        let source = originalText
        let targetLanguage = targetLanguageIdentifier

        if let html = originalHTML {
            await performRichTranslation(
                of: html,
                using: session,
                activeRequestID: activeRequestID,
                targetLanguage: targetLanguage
            )
            return
        }

        let chunks = DocumentTextProcessor.translationChunks(from: source)

        guard !chunks.isEmpty else {
            phase = .failed("文档正文为空。")
            return
        }

        do {
            var translatedChunks: [String] = []
            for (index, chunk) in chunks.enumerated() {
                guard requestID == activeRequestID else { return }

                let prepared = DeveloperTranslationProcessor.prepare(chunk)
                let translated: String
                if #available(macOS 26.4, *) {
                    let attributedText = protectedAttributedString(from: prepared.preparedText)
                    translated = try await session.translate(attributedText).targetText
                } else {
                    translated = try await session.translate(prepared.preparedText).targetText
                }
                translatedChunks.append(
                    prepared.finalized(
                        with: translated,
                        targetLanguage: targetLanguage
                    )
                )
                translatedText = translatedChunks.joined(separator: "\n\n")
                progress = Double(index + 1) / Double(chunks.count)
            }

            guard requestID == activeRequestID else { return }
            phase = .completed
            await cache.store(text: translatedText, html: nil, for: cacheSource)
        } catch {
            guard requestID == activeRequestID else { return }
            phase = .failed(translationErrorMessage(error))
        }
    }

    func copyTranslation() {
        guard !translatedText.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let item = NSPasteboardItem()
        item.setString(translatedText, forType: .string)
        if let translatedHTML,
           let data = translatedHTML.data(using: .utf8) {
            item.setData(data, forType: .html)
        }
        pasteboard.writeObjects([item])
    }

    func openAccessibilitySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    func errorMessage() -> String? {
        guard case let .failed(message) = phase else { return nil }
        return message
    }

    private func loadSupportedTargetLanguages() async {
        let sourceLanguage = Locale.Language(identifier: "en")
        let availability = LanguageAvailability()
        let availableLanguages = await availability.supportedLanguages
        var targets: [TranslationTarget] = []

        for language in availableLanguages where !language.isEquivalent(to: sourceLanguage) {
            let status = await availability.status(
                from: sourceLanguage,
                to: language
            )
            switch status {
            case .installed, .supported:
                targets.append(TranslationTarget(language: language))
            case .unsupported:
                continue
            @unknown default:
                continue
            }
        }

        let uniqueTargets = Dictionary(
            targets.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        ).map(\.value)

        if !uniqueTargets.isEmpty {
            targetLanguages = TranslationTarget.sorted(uniqueTargets)
        }

        let selectedLanguage = Locale.Language(identifier: targetLanguageIdentifier)
        if let equivalentTarget = targetLanguages.first(where: {
            Locale.Language(identifier: $0.id).isEquivalent(to: selectedLanguage)
        }) {
            targetLanguageIdentifier = equivalentTarget.id
        } else if let firstTarget = targetLanguages.first {
            targetLanguageIdentifier = firstTarget.id
        }
        UserDefaults.standard.set(
            targetLanguageIdentifier,
            forKey: "translation.targetLanguage.v1"
        )
        isLoadingTargetLanguages = false
    }

    private func useCacheOrBeginTranslation(requestID activeRequestID: UUID) async {
        guard requestID == activeRequestID else { return }
        cacheSource = """
        target=\(targetLanguageIdentifier)
        profile=developer-v2
        \(capturedSource)
        """

        if let cached = await cache.translation(for: cacheSource),
           originalHTML == nil || cached.html != nil {
            guard requestID == activeRequestID else { return }
            translatedText = cached.text
            translatedHTML = cached.html
            progress = 1
            phase = .completed
            return
        }

        guard requestID == activeRequestID else { return }
        phase = .translating
        configureTranslationSession()
    }

    private func configureTranslationSession() {
        let source = Locale.Language(identifier: "en")
        let target = Locale.Language(identifier: targetLanguageIdentifier)

        if var currentConfiguration = translationConfiguration,
           currentConfiguration.source == source,
           currentConfiguration.target == target {
            currentConfiguration.invalidate()
            translationConfiguration = currentConfiguration
            return
        }

        if #available(macOS 26.4, *) {
            translationConfiguration = TranslationSession.Configuration(
                source: source,
                target: target,
                preferredStrategy: .highFidelity
            )
        } else {
            translationConfiguration = TranslationSession.Configuration(
                source: source,
                target: target
            )
        }
    }

    @available(macOS 26.4, *)
    private func protectedAttributedString(from text: String) -> AttributedString {
        var attributed = AttributedString(text)
        for range in DocumentTextProcessor.protectedRanges(in: text) {
            guard let stringRange = Range(range, in: text),
                  let lowerBound = AttributedString.Index(stringRange.lowerBound, within: attributed),
                  let upperBound = AttributedString.Index(stringRange.upperBound, within: attributed) else {
                continue
            }
            attributed[lowerBound..<upperBound].translation.skipsTranslation = true
        }
        return attributed
    }

    private func performRichTranslation(
        of html: String,
        using session: TranslationSession,
        activeRequestID: UUID,
        targetLanguage: String
    ) async {
        let segments = HTMLDocumentProcessor.translationSegments(in: html)
        guard !segments.isEmpty else {
            phase = .failed("没有在文档中找到可翻译的正文。")
            return
        }

        let preparedSegments = Dictionary(
            uniqueKeysWithValues: segments.map {
                ($0.id, DeveloperTranslationProcessor.prepare($0.text))
            }
        )
        let requests: [TranslationSession.Request] = segments.map { segment in
            let prepared = preparedSegments[segment.id]!
            if #available(macOS 26.4, *) {
                return TranslationSession.Request(
                    sourceText: protectedAttributedString(from: prepared.preparedText),
                    clientIdentifier: String(segment.id)
                )
            }
            return TranslationSession.Request(
                sourceText: prepared.preparedText,
                clientIdentifier: String(segment.id)
            )
        }

        do {
            var translations: [Int: String] = [:]
            for try await response in session.translate(batch: requests) {
                guard requestID == activeRequestID else { return }
                guard let identifier = response.clientIdentifier,
                      let segmentID = Int(identifier),
                      let prepared = preparedSegments[segmentID] else {
                    continue
                }
                translations[segmentID] = prepared.finalized(
                    with: response.targetText,
                    targetLanguage: targetLanguage
                )
                progress = Double(translations.count) / Double(segments.count)
            }

            guard requestID == activeRequestID else { return }
            guard translations.count == segments.count else {
                phase = .failed("部分文档段落没有完成翻译，请重试。")
                return
            }

            let translatedDocument = HTMLDocumentProcessor.replacingText(
                in: html,
                segments: segments,
                translations: translations
            )
            let renderedHTML = HTMLDocumentProcessor.settingDocumentLanguage(
                in: translatedDocument,
                languageIdentifier: targetLanguage,
                rightToLeft: Locale.Language(identifier: targetLanguage)
                    .characterDirection == .rightToLeft
            )
            translatedHTML = renderedHTML
            translatedText = plainText(from: renderedHTML)
            progress = 1
            phase = .completed
            await cache.store(
                text: translatedText,
                html: renderedHTML,
                for: cacheSource
            )
        } catch {
            guard requestID == activeRequestID else { return }
            phase = .failed(translationErrorMessage(error))
        }
    }

    private func plainText(from html: String) -> String {
        HTMLDocumentProcessor.plainText(in: html)
    }

    private func translationErrorMessage(_ error: Error) -> String {
        let message = error.localizedDescription
        if message.localizedCaseInsensitiveContains("not installed") {
            return "英语到\(selectedTargetLanguage.localizedName)的系统翻译语言包尚未安装，请按系统提示下载后重试。"
        }
        if message.localizedCaseInsensitiveContains("unsupported") {
            return "当前系统不支持英语到\(selectedTargetLanguage.localizedName)的翻译。"
        }
        return "翻译失败：\(message)"
    }
}
