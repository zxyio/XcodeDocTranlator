import XCTest
@testable import XcodeDocTranslatorCore

final class DocumentTextProcessorTests: XCTestCase {
    func testNormalizeRemovesDuplicateLinesAndExtraWhitespace() {
        let input = """

          Overview
          Overview


          Use this API to create a view.

        """

        XCTAssertEqual(
            DocumentTextProcessor.normalize(input),
            "Overview\n\nUse this API to create a view."
        )
    }

    func testDocumentationDetectionRejectsShortUIText() {
        XCTAssertFalse(
            DocumentTextProcessor.isLikelyDeveloperDocumentation("Search documentation")
        )
        XCTAssertTrue(
            DocumentTextProcessor.isLikelyDeveloperDocumentation(
                """
                Overview

                Use this framework to build a responsive interface for your app. The API
                provides views, controls, layout tools, and data flow features for Apple
                platforms. Start with the topics below and follow the linked examples.
                """
            )
        )
    }

    func testChunksStayWithinRequestedLength() {
        let paragraph = String(repeating: "This is a documentation sentence. ", count: 90)
        let chunks = DocumentTextProcessor.translationChunks(
            from: paragraph,
            maximumLength: 240
        )

        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 240 })
    }

    func testProtectedRangesCoverDeveloperIdentifiers() {
        let text = """
        Create a `NavigationStack`, call view.navigationTitle("Home"), then inspect \
        responseBodyV2 and notification_type.
        """
        let protectedText = DocumentTextProcessor.protectedRanges(in: text).compactMap {
            Range($0, in: text).map { String(text[$0]) }
        }.joined(separator: " ")

        XCTAssertTrue(protectedText.contains("NavigationStack"))
        XCTAssertTrue(protectedText.contains("view.navigationTitle"))
        XCTAssertTrue(protectedText.contains("responseBodyV2"))
        XCTAssertTrue(protectedText.contains("notification_type"))
    }

    func testCodeDominantLinesAreDetected() {
        XCTAssertTrue(DocumentTextProcessor.isCodeDominant("func body() -> some View {"))
        XCTAssertTrue(DocumentTextProcessor.isCodeDominant("import SwiftUI"))
        XCTAssertFalse(DocumentTextProcessor.isCodeDominant("Use this view to display content."))
    }

    func testHTMLSegmentsPreserveMarkupAndSkipCode() {
        let html = """
        <article>
          <h1>NavigationStack</h1>
          <p>Use <code>NavigationStack(path:root:)</code> to present views.</p>
          <a href="https://developer.apple.com/example">See Also</a>
          <img src="diagram.png" alt="Navigation diagram">
        </article>
        """
        let segments = HTMLDocumentProcessor.translationSegments(in: html)

        XCTAssertEqual(
            segments.map(\.text),
            ["NavigationStack", "Use", "to present views.", "See Also"]
        )

        let translated = HTMLDocumentProcessor.replacingText(
            in: html,
            segments: segments,
            translations: Dictionary(
                uniqueKeysWithValues: segments.map { ($0.id, "中译：\($0.text)") }
            )
        )

        XCTAssertTrue(translated.contains("<h1>中译：NavigationStack</h1>"))
        XCTAssertTrue(translated.contains("<code>NavigationStack(path:root:)</code>"))
        XCTAssertTrue(translated.contains(#"href="https://developer.apple.com/example""#))
        XCTAssertTrue(translated.contains(#"<img src="diagram.png""#))
    }

    func testHTMLEntitiesAreDecodedAndEscapedDuringReplacement() {
        let html = "<p>Use A &amp; B &lt; C.</p>"
        let segments = HTMLDocumentProcessor.translationSegments(in: html)

        XCTAssertEqual(segments.map(\.text), ["Use A & B < C."])
        XCTAssertEqual(
            HTMLDocumentProcessor.replacingText(
                in: html,
                segments: segments,
                translations: [0: "使用 A & B < C。"]
            ),
            "<p>使用 A &amp; B &lt; C。</p>"
        )
    }

    func testPlainTextKeepsCodeAndParagraphBoundaries() {
        let html = """
        <h1>Navigation</h1>
        <p>Use <code>NavigationStack</code> to show content.</p>
        <ul><li>First topic</li><li>Second topic</li></ul>
        <script>ignoreMe()</script>
        """

        XCTAssertEqual(
            HTMLDocumentProcessor.plainText(in: html),
            """
            Navigation

            Use NavigationStack to show content.

            • First topic
            • Second topic
            """
        )
    }

    func testFallbackDocumentNeverDropsPlainTextBody() {
        let source = """
        AppKit
        Construct and manage a graphical interface for your macOS app.
        Overview
        AppKit contains the objects you need to build the user interface.
        start of code block
        import AppKit
        let window = NSWindow()
        end of code block
        """

        let html = HTMLDocumentProcessor.fallbackDocument(fromPlainText: source)

        XCTAssertTrue(html.contains("<h1>AppKit</h1>"))
        XCTAssertTrue(html.contains("<h2>Overview</h2>"))
        XCTAssertTrue(html.contains("<p>AppKit contains the objects"))
        XCTAssertTrue(html.contains("<pre><code>import AppKit"))
        XCTAssertFalse(html.contains("start of code block"))
        XCTAssertTrue(
            HTMLDocumentProcessor.plainText(in: html)
                .contains("Construct and manage a graphical interface")
        )
    }

    func testDeveloperTermsAreProtectedAndRestored() {
        let source = "Use AppKit with SwiftUI and view.navigationTitle(\"Home\")."
        let prepared = DeveloperTranslationProcessor.prepare(source)

        XCTAssertFalse(prepared.preparedText.contains("AppKit"))
        XCTAssertFalse(prepared.preparedText.contains("SwiftUI"))
        XCTAssertEqual(
            prepared.finalized(with: "使用 __XCDOC_TERM_0__、__XCDOC_TERM_1__ 和 __XCDOC_TERM_2__。"),
            "使用 AppKit、SwiftUI 和 view.navigationTitle(\"Home\")。"
        )
    }

    func testFullyProtectedFrameworkNameIsNeverTranslated() {
        let prepared = DeveloperTranslationProcessor.prepare("AppKit")

        XCTAssertTrue(prepared.isFullyProtected)
        XCTAssertEqual(prepared.finalized(with: "应用程序套件"), "AppKit")
    }

    func testDeveloperGlossaryCorrectsMachineLikeTerms() {
        XCTAssertEqual(
            DeveloperTranslationProcessor.polish(
                source: "Cocoa Bindings",
                translation: "可可结合"
            ),
            "Cocoa 绑定"
        )
        XCTAssertEqual(
            DeveloperTranslationProcessor.polish(
                source: "Manage views, properties, and delegates.",
                translation: "管理查看、财产和代表。"
            ),
            "管理视图、属性和代理。"
        )
        XCTAssertEqual(
            DeveloperTranslationProcessor.polish(
                source: "Update a Live Activity in the Dynamic Island.",
                translation: "在动态岛中更新现场活动。"
            ),
            "在灵动岛中更新实时活动。"
        )
    }

    func testNonChineseTranslationOnlyRestoresProtectedTerms() {
        let prepared = DeveloperTranslationProcessor.prepare("Use AppKit views.")
        let translated = prepared.finalized(
            with: "Utiliser __XCDOC_TERM_0__ vues.",
            targetLanguage: "fr"
        )

        XCTAssertEqual(translated, "Utiliser AppKit vues.")
        XCTAssertTrue(
            DeveloperTranslationProcessor.usesSimplifiedChineseGlossary("zh")
        )
    }

    func testDocumentLanguageMetadataSupportsRightToLeftText() {
        let html = #"<html lang="en"><body><p>Text</p></body></html>"#
        let localized = HTMLDocumentProcessor.settingDocumentLanguage(
            in: html,
            languageIdentifier: "ar",
            rightToLeft: true
        )

        XCTAssertTrue(localized.contains(#"<html lang="ar" dir="rtl">"#))
        XCTAssertFalse(localized.contains(#"lang="en""#))
    }
}
