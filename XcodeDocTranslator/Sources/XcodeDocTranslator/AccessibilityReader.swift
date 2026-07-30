import AppKit
import ApplicationServices
import XcodeDocTranslatorCore

struct CapturedDocumentation {
    let title: String
    let text: String
    let html: String?
    let baseURL: URL?
    let usedClipboardFallback: Bool
}

enum DocumentationCaptureError: LocalizedError {
    case accessibilityPermissionRequired
    case xcodeNotRunning
    case documentationWindowNotFound
    case contentNotReadable

    var errorDescription: String? {
        switch self {
        case .accessibilityPermissionRequired:
            return "需要开启“辅助功能”权限，才能读取 Xcode 文档。"
        case .xcodeNotRunning:
            return "没有检测到正在运行的 Xcode。"
        case .documentationWindowNotFound:
            return "请先在 Xcode 中打开 Developer Documentation 窗口。"
        case .contentNotReadable:
            return "没有读到文档正文。请点击一下文档正文后再试。"
        }
    }
}

@MainActor
final class AccessibilityReader {
    private let xcodeBundleIdentifier = "com.apple.dt.Xcode"

    func captureCurrentDocumentation(promptForPermission: Bool = true) async throws -> CapturedDocumentation {
        guard isAccessibilityTrusted(prompt: promptForPermission) else {
            throw DocumentationCaptureError.accessibilityPermissionRequired
        }

        guard let xcode = NSRunningApplication.runningApplications(
            withBundleIdentifier: xcodeBundleIdentifier
        ).first else {
            throw DocumentationCaptureError.xcodeNotRunning
        }

        let application = AXUIElementCreateApplication(xcode.processIdentifier)
        guard let window: AXUIElement = attribute(kAXFocusedWindowAttribute, from: application)
            ?? documentationWindow(in: application) else {
            throw DocumentationCaptureError.documentationWindowNotFound
        }

        let title: String = attribute(kAXTitleAttribute, from: window) ?? "Xcode Developer Documentation"
        guard title.localizedCaseInsensitiveContains("Documentation")
            || containsDocumentationIdentifier(window) else {
            throw DocumentationCaptureError.documentationWindowNotFound
        }

        let accessibilityDocument = structuredDocument(in: window)

        if let copiedDocument = try? await copyFocusedDocument(from: xcode),
           DocumentTextProcessor.isLikelyDeveloperDocumentation(copiedDocument.text) {
            let html = bestFormattedHTML(
                clipboardHTML: copiedDocument.html,
                accessibilityHTML: accessibilityDocument?.html,
                sourceText: copiedDocument.text
            )
            return CapturedDocumentation(
                title: cleanTitle(title),
                text: DocumentTextProcessor.normalize(copiedDocument.text),
                html: html,
                baseURL: copiedDocument.baseURL ?? accessibilityDocument?.baseURL,
                usedClipboardFallback: true
            )
        }

        let accessibilityText = bestTextCandidate(in: window)
        guard DocumentTextProcessor.isLikelyDeveloperDocumentation(accessibilityText) else {
            throw DocumentationCaptureError.contentNotReadable
        }

        let html = bestFormattedHTML(
            clipboardHTML: nil,
            accessibilityHTML: accessibilityDocument?.html,
            sourceText: accessibilityText
        )
        return CapturedDocumentation(
            title: cleanTitle(title),
            text: DocumentTextProcessor.normalize(accessibilityText),
            html: html,
            baseURL: accessibilityDocument?.baseURL,
            usedClipboardFallback: false
        )
    }

    func isAccessibilityTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    private func documentationWindow(in application: AXUIElement) -> AXUIElement? {
        let windows: [AXUIElement] = attribute(kAXWindowsAttribute, from: application) ?? []
        return windows.first { window in
            let title: String = attribute(kAXTitleAttribute, from: window) ?? ""
            return title.localizedCaseInsensitiveContains("Documentation")
                || containsDocumentationIdentifier(window)
        }
    }

    private func containsDocumentationIdentifier(_ window: AXUIElement) -> Bool {
        let identifier: String = attribute(kAXIdentifierAttribute, from: window) ?? ""
        return identifier.localizedCaseInsensitiveContains("Documentation")
    }

    private func bestTextCandidate(in window: AXUIElement) -> String {
        let webAreaTexts = documentationWebAreas(in: window)
            .map { collectReadableText(in: $0, remaining: 2_500) }
            .filter(DocumentTextProcessor.isLikelyDeveloperDocumentation)

        if let bestWebArea = webAreaTexts.max(by: { $0.count < $1.count }) {
            return bestWebArea
        }

        return collectReadableText(in: window, remaining: 3_500)
    }

    private func documentationWebAreas(in window: AXUIElement) -> [AXUIElement] {
        var webAreas: [AXUIElement] = []
        collectElements(
            in: window,
            matchingRoles: ["AXWebArea"],
            result: &webAreas,
            remaining: 2_500
        )
        return webAreas
    }

    private func structuredDocument(in window: AXUIElement) -> AccessibilityDocument? {
        let candidates = documentationWebAreas(in: window).compactMap { webArea
            -> (element: AXUIElement, text: String)? in
            let text = collectReadableText(in: webArea, remaining: 2_500)
            guard DocumentTextProcessor.isLikelyDeveloperDocumentation(text) else {
                return nil
            }
            return (webArea, text)
        }

        guard let webArea = candidates.max(by: { $0.text.count < $1.text.count })?.element else {
            return nil
        }

        var remaining = 3_500
        let content = renderChildren(
            of: webArea,
            remaining: &remaining,
            flushAtSentenceBoundary: true
        )
        guard !content.isEmpty else { return nil }

        return AccessibilityDocument(
            html: """
            <!doctype html>
            <html>
              <head><meta charset="utf-8"></head>
              <body><article class="xcode-documentation">\(content)</article></body>
            </html>
            """,
            baseURL: elementURL(webArea)
        )
    }

    private func renderChildren(
        of element: AXUIElement,
        remaining: inout Int,
        flushAtSentenceBoundary: Bool
    ) -> String {
        let children: [AXUIElement] = attribute(kAXChildrenAttribute, from: element) ?? []
        var output = ""
        var inlineBuffer = ""

        func flushInlineBuffer() {
            guard !inlineBuffer.isEmpty else { return }
            output += "<p>\(inlineBuffer)</p>"
            inlineBuffer = ""
        }

        for child in children where remaining > 0 {
            guard let rendered = renderElement(
                child,
                remaining: &remaining
            ) else {
                continue
            }

            switch rendered {
            case let .inline(html, endsSentence):
                inlineBuffer += html
                if flushAtSentenceBoundary, endsSentence {
                    flushInlineBuffer()
                }
            case let .block(html):
                flushInlineBuffer()
                output += html
            }
        }
        flushInlineBuffer()
        return output
    }

    private func renderElement(
        _ element: AXUIElement,
        remaining: inout Int
    ) -> RenderedAccessibilityNode? {
        guard remaining > 0 else { return nil }
        remaining -= 1

        let role: String = attribute(kAXRoleAttribute, from: element) ?? ""
        switch role {
        case kAXHeadingRole:
            let title = elementLabel(element)
            guard !title.isEmpty else { return nil }
            let rawLevel: Int = attribute(kAXValueAttribute, from: element) ?? 2
            let level = min(max(rawLevel, 1), 6)
            return .block("<h\(level)>\(escapeHTML(title))</h\(level)>")

        case "AXLink":
            let title = elementLabel(element)
            guard !title.isEmpty else { return nil }
            guard let url = elementURL(element) else {
                return .inline(escapeHTML(title), endsSentence: false)
            }
            return .inline(
                "<a href=\"\(escapeHTMLAttribute(url.absoluteString))\">\(escapeHTML(title))</a>",
                endsSentence: false
            )

        case kAXImageRole:
            let description: String = attribute(kAXDescriptionAttribute, from: element) ?? ""
            let title = description.isEmpty ? elementLabel(element) : description
            guard let url = elementURL(element) else {
                return title.isEmpty
                    ? nil
                    : .block("<figure><figcaption>\(escapeHTML(title))</figcaption></figure>")
            }
            return .block(
                "<figure><img src=\"\(escapeHTMLAttribute(url.absoluteString))\" alt=\"\(escapeHTMLAttribute(title))\"></figure>"
            )

        case kAXStaticTextRole, kAXTextAreaRole:
            let title = textAttribute(kAXTitleAttribute, from: element)
            let value = textAttribute(kAXValueAttribute, from: element)
            let text = firstNonEmptyText([value, title])
            let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedText.isEmpty else { return nil }
            return .inline(
                escapeHTML(text),
                endsSentence: trimmedText
                    .last
                    .map { ".!?。！？".contains($0) } ?? false
            )

        default:
            let identifier: String = attribute(kAXIdentifierAttribute, from: element) ?? ""
            let description: String = attribute(kAXDescriptionAttribute, from: element) ?? ""
            let semanticName = (identifier + " " + description).lowercased()
            if containsCodeBlockMarker(in: element, remaining: 40) {
                let code = codeText(in: element, remaining: 1_000)
                guard !code.isEmpty else { return nil }
                return .block("<pre><code>\(escapeHTML(code))</code></pre>")
            }
            if semanticName.contains("grid of links") {
                let content = renderLinkGridChildren(
                    of: element,
                    remaining: &remaining
                )
                guard !content.isEmpty else { return nil }
                return .block("<section class=\"link-grid\">\(content)</section>")
            }

            let content = renderChildren(
                of: element,
                remaining: &remaining,
                flushAtSentenceBoundary: false
            )
            guard !content.isEmpty else { return nil }

            let className: String
            if semanticName.contains("language") {
                className = "language-switcher"
            } else if semanticName.contains("availability") {
                className = "availability"
            } else if semanticName.contains("important") {
                className = "callout important"
            } else if semanticName.contains("warning") {
                className = "callout warning"
            } else if semanticName.contains("note") {
                className = "callout note"
            } else {
                className = "documentation-section"
            }
            return .block("<section class=\"\(className)\">\(content)</section>")
        }
    }

    private func renderLinkGridChildren(
        of element: AXUIElement,
        remaining: inout Int
    ) -> String {
        let children: [AXUIElement] = attribute(kAXChildrenAttribute, from: element) ?? []
        var output = ""

        for child in children where remaining > 0 {
            guard let rendered = renderElement(
                child,
                remaining: &remaining
            ) else {
                continue
            }
            switch rendered {
            case let .inline(html, _):
                output += "<div class=\"link-card\">\(html)</div>"
            case let .block(html):
                output += "<div class=\"link-card\">\(html)</div>"
            }
        }
        return output
    }

    private func containsCodeBlockMarker(
        in element: AXUIElement,
        remaining: Int
    ) -> Bool {
        guard remaining > 0 else { return false }
        let role: String = attribute(kAXRoleAttribute, from: element) ?? ""
        if role == kAXStaticTextRole {
            let value = textAttribute(kAXValueAttribute, from: element) ?? ""
            if value.trimmingCharacters(in: .whitespacesAndNewlines)
                .localizedCaseInsensitiveCompare("start of code block") == .orderedSame {
                return true
            }
        }

        let children: [AXUIElement] = attribute(kAXChildrenAttribute, from: element) ?? []
        return children.contains {
            containsCodeBlockMarker(in: $0, remaining: remaining - 1)
        }
    }

    private func codeText(in element: AXUIElement, remaining: Int) -> String {
        var pieces: [(text: String, position: CGPoint?)] = []
        var budget = remaining
        collectCodePieces(in: element, pieces: &pieces, remaining: &budget)

        var output = ""
        var previousY: CGFloat?
        for piece in pieces {
            if let y = piece.position?.y,
               let previousY,
               abs(y - previousY) > 2,
               !output.hasSuffix("\n") {
                output.append("\n")
            }
            output.append(piece.text)
            if let y = piece.position?.y {
                previousY = y
            }
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func collectCodePieces(
        in element: AXUIElement,
        pieces: inout [(text: String, position: CGPoint?)],
        remaining: inout Int
    ) {
        guard remaining > 0 else { return }
        remaining -= 1

        let role: String = attribute(kAXRoleAttribute, from: element) ?? ""
        if role == kAXStaticTextRole {
            let value = textAttribute(kAXValueAttribute, from: element) ?? ""
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty,
               trimmed.localizedCaseInsensitiveCompare("start of code block") != .orderedSame {
                pieces.append((value, elementPosition(element)))
            }
            return
        }

        let children: [AXUIElement] = attribute(kAXChildrenAttribute, from: element) ?? []
        for child in children where remaining > 0 {
            collectCodePieces(in: child, pieces: &pieces, remaining: &remaining)
        }
    }

    private func elementPosition(_ element: AXUIElement) -> CGPoint? {
        guard let value: AXValue = attribute(kAXPositionAttribute, from: element),
              AXValueGetType(value) == .cgPoint else {
            return nil
        }
        var point = CGPoint.zero
        guard AXValueGetValue(value, .cgPoint, &point) else { return nil }
        return point
    }

    private func elementLabel(_ element: AXUIElement) -> String {
        let title = textAttribute(kAXTitleAttribute, from: element)
        let value = textAttribute(kAXValueAttribute, from: element)
        return firstNonEmptyText([title, value])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func firstNonEmptyText(_ candidates: [String?]) -> String {
        candidates.compactMap { $0 }.first {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? ""
    }

    private func elementURL(_ element: AXUIElement) -> URL? {
        if let url: URL = attribute(kAXURLAttribute, from: element) {
            return url
        }
        if let rawURL: String = attribute(kAXURLAttribute, from: element),
           let url = URL(string: rawURL) {
            return url
        }
        if let rawValue: String = attribute(kAXValueAttribute, from: element),
           let url = URL(string: rawValue),
           url.scheme != nil {
            return url
        }
        return nil
    }

    private func escapeHTML(_ text: String) -> String {
        HTMLDocumentProcessor.escapeHTML(text)
    }

    private func escapeHTMLAttribute(_ text: String) -> String {
        escapeHTML(text)
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private func collectElements(
        in element: AXUIElement,
        matchingRoles roles: Set<String>,
        result: inout [AXUIElement],
        remaining: Int
    ) {
        guard remaining > 0 else { return }
        let role: String = attribute(kAXRoleAttribute, from: element) ?? ""
        if roles.contains(role) {
            result.append(element)
        }

        let children: [AXUIElement] = attribute(kAXChildrenAttribute, from: element) ?? []
        var budget = remaining - 1
        for child in children where budget > 0 {
            collectElements(in: child, matchingRoles: roles, result: &result, remaining: budget)
            budget -= 1
        }
    }

    private func collectReadableText(in root: AXUIElement, remaining: Int) -> String {
        var lines: [String] = []
        collectReadableText(
            in: root,
            lines: &lines,
            remaining: remaining,
            excluded: false
        )
        return lines.joined(separator: "\n")
    }

    private func collectReadableText(
        in element: AXUIElement,
        lines: inout [String],
        remaining: Int,
        excluded: Bool
    ) {
        guard remaining > 0 else { return }

        let identifier: String = attribute(kAXIdentifierAttribute, from: element) ?? ""
        let description: String = attribute(kAXDescriptionAttribute, from: element) ?? ""
        let shouldExclude = excluded
            || identifier.localizedCaseInsensitiveContains("documentation navigator")
            || description.localizedCaseInsensitiveContains("documentation navigator")

        guard !shouldExclude else { return }

        let role: String = attribute(kAXRoleAttribute, from: element) ?? ""
        let children: [AXUIElement] = attribute(kAXChildrenAttribute, from: element) ?? []
        let readableRoles: Set<String> = [
            kAXStaticTextRole as String,
            kAXHeadingRole as String,
            "AXLink",
            kAXTextAreaRole as String
        ]

        if readableRoles.contains(role) {
            let value = textAttribute(kAXValueAttribute, from: element)
            let title = textAttribute(kAXTitleAttribute, from: element)
            let text = role == "AXLink"
                ? firstNonEmptyText([title, value])
                : firstNonEmptyText([value, title])
            appendUnique(text, to: &lines)
        } else if children.isEmpty, role == kAXGroupRole as String {
            let value = textAttribute(kAXValueAttribute, from: element)
            if let value {
                appendUnique(value, to: &lines)
            }
        }

        var budget = remaining - 1
        for child in children where budget > 0 {
            collectReadableText(
                in: child,
                lines: &lines,
                remaining: budget,
                excluded: false
            )
            budget -= 1
        }
    }

    private func appendUnique(_ text: String, to lines: inout [String]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, lines.last != trimmed else { return }
        lines.append(trimmed)
    }

    private func copyFocusedDocument(from xcode: NSRunningApplication) async throws -> ClipboardDocument {
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != xcodeBundleIdentifier {
            xcode.activate()
            try await Task.sleep(for: .milliseconds(220))
        }

        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot(pasteboard: pasteboard)
        defer { snapshot.restore(to: pasteboard) }

        pasteboard.clearContents()
        postKey(0, flags: .maskCommand)
        try await Task.sleep(for: .milliseconds(80))
        postKey(8, flags: .maskCommand)
        try await Task.sleep(for: .milliseconds(180))
        postKey(53, flags: [])

        let text = pasteboard.string(forType: .string) ?? ""
        let html = clipboardHTML(from: pasteboard)
        let baseURL = clipboardBaseURL(from: pasteboard, html: html)
        return ClipboardDocument(text: text, html: html, baseURL: baseURL)
    }

    private func clipboardHTML(from pasteboard: NSPasteboard) -> String? {
        let htmlTypes: [NSPasteboard.PasteboardType] = [
            .html,
            NSPasteboard.PasteboardType("Apple HTML pasteboard type")
        ]

        for type in htmlTypes {
            if let data = pasteboard.data(forType: type),
               let html = decodedString(from: data),
               isLikelyHTML(html) {
                return html
            }
        }

        let richTextTypes: [(NSPasteboard.PasteboardType, NSAttributedString.DocumentType)] = [
            (.rtf, .rtf),
            (.rtfd, .rtfd)
        ]
        for (pasteboardType, documentType) in richTextTypes {
            guard let data = pasteboard.data(forType: pasteboardType),
                  let attributed = try? NSAttributedString(
                    data: data,
                    options: [.documentType: documentType],
                    documentAttributes: nil
                  ),
                  let htmlData = try? attributed.data(
                    from: NSRange(location: 0, length: attributed.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.html]
                  ),
                  let html = String(data: htmlData, encoding: .utf8) else {
                continue
            }
            return html
        }
        return nil
    }

    private func bestFormattedHTML(
        clipboardHTML: String?,
        accessibilityHTML: String?,
        sourceText: String
    ) -> String? {
        let sourceCount = meaningfulCharacterCount(sourceText)
        let candidates = [clipboardHTML, accessibilityHTML].compactMap { html -> (String, Int)? in
            guard let html else { return nil }
            return (
                html,
                meaningfulCharacterCount(HTMLDocumentProcessor.plainText(in: html))
            )
        }
        guard let best = candidates.max(by: { $0.1 < $1.1 }),
              sourceCount == 0 || best.1 >= Int(Double(sourceCount) * 0.55) else {
            return HTMLDocumentProcessor.fallbackDocument(fromPlainText: sourceText)
        }
        return best.0
    }

    private func meaningfulCharacterCount(_ text: String) -> Int {
        text.unicodeScalars.reduce(into: 0) { count, scalar in
            if CharacterSet.alphanumerics.contains(scalar) {
                count += 1
            }
        }
    }

    private func isLikelyHTML(_ text: String) -> Bool {
        let pattern = #"(?i)<(?:html|body|article|main|section|div|p|h[1-6]|ul|ol|table|img|a)\b"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    private func decodedString(from data: Data) -> String? {
        for encoding in [String.Encoding.utf8, .unicode, .utf16LittleEndian, .utf16BigEndian] {
            if let value = String(data: data, encoding: encoding) {
                return value
            }
        }
        return nil
    }

    private func clipboardBaseURL(from pasteboard: NSPasteboard, html: String?) -> URL? {
        if let rawURL = pasteboard.string(forType: .URL),
           let url = URL(string: rawURL) {
            return url
        }

        guard let html else { return nil }
        let patterns = [
            #"(?i)SourceURL:\s*([^\r\n]+)"#,
            #"(?i)<base[^>]+href\s*=\s*["']([^"']+)["']"#
        ]
        let fullRange = NSRange(html.startIndex..<html.endIndex, in: html)
        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern),
                  let match = expression.firstMatch(in: html, range: fullRange),
                  let range = Range(match.range(at: 1), in: html),
                  let url = URL(string: String(html[range])) else {
                continue
            }
            return url
        }
        return nil
    }

    private func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func cleanTitle(_ title: String) -> String {
        title.replacingOccurrences(of: " | Documentation", with: "")
    }

    private func attribute<T>(_ name: String, from element: AXUIElement) -> T? {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &rawValue)
        guard error == .success else { return nil }
        return rawValue as? T
    }

    private func textAttribute(_ name: String, from element: AXUIElement) -> String? {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &rawValue)
        guard error == .success, let rawValue else { return nil }
        if let value = rawValue as? String {
            return value
        }
        if let value = rawValue as? NSAttributedString {
            return value.string
        }
        return nil
    }
}

private struct ClipboardDocument {
    let text: String
    let html: String?
    let baseURL: URL?
}

private struct AccessibilityDocument {
    let html: String
    let baseURL: URL?
}

private enum RenderedAccessibilityNode {
    case inline(String, endsSentence: Bool)
    case block(String)
}

private struct PasteboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    init(pasteboard: NSPasteboard) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in
                item.data(forType: type).map { (type, $0) }
            })
        }
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let restoredItems = items.map { values -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in values {
                item.setData(data, forType: type)
            }
            return item
        }
        if !restoredItems.isEmpty {
            pasteboard.writeObjects(restoredItems)
        }
    }
}
