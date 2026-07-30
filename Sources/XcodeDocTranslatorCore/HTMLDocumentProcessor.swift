import Foundation

public struct HTMLTextSegment: Equatable, Sendable {
    public let id: Int
    public let text: String
    public let range: NSRange

    public init(id: Int, text: String, range: NSRange) {
        self.id = id
        self.text = text
        self.range = range
    }
}

public enum HTMLDocumentProcessor {
    private static let tokenExpression = try! NSRegularExpression(
        pattern: #"(?is)<!--.*?-->|<(script|style|pre|code|kbd|samp|svg)\b[^>]*>.*?</\1\s*>|<[^>]+>|([^<]+)"#
    )

    private static let namedEntities: [String: String] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "nbsp": "\u{00A0}",
        "ndash": "–",
        "mdash": "—",
        "hellip": "…",
        "lsquo": "‘",
        "rsquo": "’",
        "ldquo": "“",
        "rdquo": "”",
        "copy": "©",
        "reg": "®",
        "trade": "™",
        "middot": "·",
        "bull": "•",
        "larr": "←",
        "rarr": "→",
        "le": "≤",
        "ge": "≥",
        "times": "×",
        "plusmn": "±"
    ]

    public static func translationSegments(in html: String) -> [HTMLTextSegment] {
        let fullRange = NSRange(html.startIndex..<html.endIndex, in: html)
        let nsHTML = html as NSString
        var segments: [HTMLTextSegment] = []

        tokenExpression.enumerateMatches(in: html, range: fullRange) { match, _, _ in
            guard let match else { return }
            let textRange = match.range(at: 2)
            guard textRange.location != NSNotFound, textRange.length > 0 else { return }

            let rawText = nsHTML.substring(with: textRange)
            let leadingLength = rawText.utf16.prefix(while: {
                guard let scalar = UnicodeScalar($0) else { return false }
                return CharacterSet.whitespacesAndNewlines.contains(scalar)
            }).count
            let trailingLength = rawText.utf16.reversed().prefix(while: {
                guard let scalar = UnicodeScalar($0) else { return false }
                return CharacterSet.whitespacesAndNewlines.contains(scalar)
            }).count
            let coreLength = textRange.length - min(
                leadingLength + trailingLength,
                textRange.length
            )
            guard coreLength > 0 else { return }

            let coreRange = NSRange(
                location: textRange.location + leadingLength,
                length: coreLength
            )
            let decodedText = decodeHTMLEntities(nsHTML.substring(with: coreRange))
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard isTranslatable(decodedText) else { return }
            segments.append(
                HTMLTextSegment(
                    id: segments.count,
                    text: decodedText,
                    range: coreRange
                )
            )
        }

        return segments
    }

    public static func replacingText(
        in html: String,
        segments: [HTMLTextSegment],
        translations: [Int: String]
    ) -> String {
        let result = NSMutableString(string: html)

        for segment in segments.sorted(by: { $0.range.location > $1.range.location }) {
            guard let translation = translations[segment.id] else { continue }
            result.replaceCharacters(
                in: segment.range,
                with: escapeHTML(translation)
            )
        }

        return result as String
    }

    public static func plainText(in html: String) -> String {
        let mutable = NSMutableString(string: html)
        let fullRange = NSRange(location: 0, length: mutable.length)

        if let hiddenContent = try? NSRegularExpression(
            pattern: #"(?is)<(script|style|svg)\b[^>]*>.*?</\1\s*>"#
        ) {
            hiddenContent.replaceMatches(
                in: mutable,
                range: fullRange,
                withTemplate: ""
            )
        }

        replaceMatches(
            in: mutable,
            pattern: #"(?is)<br\s*/?\s*>"#,
            with: "\n"
        )
        replaceMatches(
            in: mutable,
            pattern: #"(?is)<li\b[^>]*>"#,
            with: "\n• "
        )
        replaceMatches(
            in: mutable,
            pattern: #"(?is)</(?:p|div|section|article|h[1-6]|ul|ol|dl|dt|dd|blockquote|pre|table|tr|figure)\s*>"#,
            with: "\n"
        )
        replaceMatches(
            in: mutable,
            pattern: #"(?is)<[^>]+>"#,
            with: ""
        )

        let decoded = decodeHTMLEntities(mutable as String)
            .replacingOccurrences(of: "\u{00A0}", with: " ")
        return DocumentTextProcessor.normalize(decoded)
    }

    public static func fallbackDocument(fromPlainText text: String) -> String {
        let normalized = DocumentTextProcessor.normalize(text)
        let lines = normalized.components(separatedBy: "\n")
        var body = ""
        var codeLines: [String] = []
        var insideMarkedCodeBlock = false
        var hasTitle = false

        func flushCode() {
            guard !codeLines.isEmpty else { return }
            body += "<pre><code>\(escapeHTML(codeLines.joined(separator: "\n")))</code></pre>"
            codeLines.removeAll(keepingCapacity: true)
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.localizedCaseInsensitiveCompare("start of code block") == .orderedSame {
                flushCode()
                insideMarkedCodeBlock = true
                continue
            }
            if trimmed.localizedCaseInsensitiveCompare("end of code block") == .orderedSame {
                flushCode()
                insideMarkedCodeBlock = false
                continue
            }
            if insideMarkedCodeBlock {
                codeLines.append(line)
                continue
            }
            if trimmed.isEmpty {
                flushCode()
                continue
            }
            if DocumentTextProcessor.isCodeDominant(line) {
                codeLines.append(line)
                continue
            }

            flushCode()
            let escaped = escapeHTML(trimmed)
            if !hasTitle {
                body += "<h1>\(escaped)</h1>"
                hasTitle = true
            } else if fallbackHeadingLevel(for: trimmed) == 2 {
                body += "<h2>\(escaped)</h2>"
            } else {
                body += "<p>\(escaped)</p>"
            }
        }
        flushCode()

        return """
        <!doctype html>
        <html>
          <head><meta charset="utf-8"></head>
          <body><article class="xcode-documentation fallback-document">\(body)</article></body>
        </html>
        """
    }

    public static func settingDocumentLanguage(
        in html: String,
        languageIdentifier: String,
        rightToLeft: Bool
    ) -> String {
        guard let expression = try? NSRegularExpression(
            pattern: #"(?i)<html\b[^>]*>"#
        ) else {
            return html
        }
        let fullRange = NSRange(html.startIndex..<html.endIndex, in: html)
        guard let match = expression.firstMatch(in: html, range: fullRange),
              let tagRange = Range(match.range, in: html) else {
            return html
        }

        var openingTag = String(html[tagRange])
        for attribute in ["lang", "dir"] {
            openingTag = openingTag.replacingOccurrences(
                of: #"\s+\#(attribute)\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }
        openingTag.removeLast()
        let language = languageIdentifier
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        openingTag += " lang=\"\(language)\" dir=\"\(rightToLeft ? "rtl" : "ltr")\">"

        var document = html
        document.replaceSubrange(tagRange, with: openingTag)
        return document
    }

    public static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    public static func decodeHTMLEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }

        let pattern = #"&(#(?:x[0-9A-Fa-f]+|[0-9]+)|[A-Za-z][A-Za-z0-9]+);"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return text
        }

        let result = NSMutableString(string: text)
        let matches = expression.matches(
            in: text,
            range: NSRange(text.startIndex..<text.endIndex, in: text)
        )

        for match in matches.reversed() {
            let entity = (text as NSString).substring(with: match.range(at: 1))
            guard let replacement = decodedEntity(entity) else { continue }
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }

    private static func isTranslatable(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let latinLetterCount = text.unicodeScalars.reduce(into: 0) { count, scalar in
            if (65...90).contains(scalar.value) || (97...122).contains(scalar.value) {
                count += 1
            }
        }
        return latinLetterCount >= 2
    }

    private static func fallbackHeadingLevel(for text: String) -> Int? {
        let headings = [
            "overview", "topics", "see also", "relationships",
            "parameters", "return value", "discussion", "declaration"
        ]
        return headings.contains(text.lowercased()) ? 2 : nil
    }

    private static func decodedEntity(_ entity: String) -> String? {
        if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
            guard let value = UInt32(entity.dropFirst(2), radix: 16),
                  let scalar = UnicodeScalar(value) else {
                return nil
            }
            return String(scalar)
        }

        if entity.hasPrefix("#") {
            guard let value = UInt32(entity.dropFirst()),
                  let scalar = UnicodeScalar(value) else {
                return nil
            }
            return String(scalar)
        }

        return namedEntities[entity.lowercased()]
    }

    private static func replaceMatches(
        in string: NSMutableString,
        pattern: String,
        with replacement: String
    ) {
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return
        }
        expression.replaceMatches(
            in: string,
            range: NSRange(location: 0, length: string.length),
            withTemplate: replacement
        )
    }
}
