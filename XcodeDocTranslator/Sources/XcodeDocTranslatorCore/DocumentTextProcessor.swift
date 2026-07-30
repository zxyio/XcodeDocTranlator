import Foundation

public enum DocumentTextProcessor {
    private static let protectedPatterns = [
        #"`[^`\n]+`"#,
        #"https?://[^\s<>()]+"#,
        #"\b[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)+\b"#,
        #"\b[A-Za-z_][A-Za-z0-9_]*\([^()\n]{0,80}\)"#,
        #"\b[a-z][a-z0-9]*(?:[A-Z][A-Za-z0-9]*)+\b"#,
        #"\b[A-Za-z][A-Za-z0-9]*(?:_[A-Za-z0-9]+)+\b"#,
        #"\b[A-Z][a-z0-9]+(?:[A-Z][A-Za-z0-9]*)+\b"#,
        #"\b[A-Z]{2,}[A-Za-z0-9_]*\b"#,
        #"\b(?:Swift|SwiftUI|UIKit|AppKit|WidgetKit|ActivityKit|Xcode|macOS|iOS|iPadOS|watchOS|tvOS|visionOS|Objective-C)\b"#
    ]

    public static func normalize(_ text: String) -> String {
        let normalizedNewlines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalizedNewlines
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var output: [String] = []
        var previousLine: String?
        var emptyLineCount = 0

        for line in lines {
            if line.isEmpty {
                emptyLineCount += 1
                if emptyLineCount <= 1, !output.isEmpty {
                    output.append("")
                }
                continue
            }

            emptyLineCount = 0
            guard line != previousLine else { continue }
            output.append(line)
            previousLine = line
        }

        while output.last?.isEmpty == true {
            output.removeLast()
        }

        return output.joined(separator: "\n")
    }

    public static func isLikelyDeveloperDocumentation(_ text: String) -> Bool {
        let normalized = normalize(text)
        guard normalized.count >= 80 else { return false }

        let latinLetters = normalized.unicodeScalars.reduce(into: 0) { count, scalar in
            if (65...90).contains(scalar.value) || (97...122).contains(scalar.value) {
                count += 1
            }
        }

        let words = normalized.split(whereSeparator: { !$0.isLetter })
        return latinLetters >= 50 && words.count >= 12
    }

    public static func translationChunks(from text: String, maximumLength: Int = 1_400) -> [String] {
        let normalized = normalize(text)
        guard !normalized.isEmpty else { return [] }

        let paragraphs = normalized.components(separatedBy: "\n\n")
        var chunks: [String] = []
        var current = ""

        func flushCurrent() {
            guard !current.isEmpty else { return }
            chunks.append(current)
            current = ""
        }

        for paragraph in paragraphs {
            if paragraph.count > maximumLength {
                flushCurrent()
                chunks.append(contentsOf: splitLongParagraph(paragraph, maximumLength: maximumLength))
                continue
            }

            let candidate = current.isEmpty ? paragraph : current + "\n\n" + paragraph
            if candidate.count <= maximumLength {
                current = candidate
            } else {
                flushCurrent()
                current = paragraph
            }
        }

        flushCurrent()
        return chunks
    }

    public static func protectedRanges(in text: String) -> [NSRange] {
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var ranges: [NSRange] = []

        if let fencedCode = try? NSRegularExpression(
            pattern: #"(?s)```.*?```"#,
            options: []
        ) {
            ranges.append(contentsOf: fencedCode.matches(in: text, range: fullRange).map(\.range))
        }

        for pattern in protectedPatterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            ranges.append(contentsOf: expression.matches(in: text, range: fullRange).map(\.range))
        }

        var location = 0
        for line in text.components(separatedBy: "\n") {
            let utf16Length = (line as NSString).length
            if isCodeDominant(line), utf16Length > 0 {
                ranges.append(NSRange(location: location, length: utf16Length))
            }
            location += utf16Length + 1
        }

        return merged(ranges)
    }

    public static func isCodeDominant(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }

        let codePrefixes = [
            "import ", "func ", "class ", "struct ", "enum ", "protocol ",
            "extension ", "let ", "var ", "@", "#", "//", "/*", "* ", "case "
        ]
        if codePrefixes.contains(where: trimmed.hasPrefix) {
            return true
        }

        if trimmed.hasSuffix("{") || trimmed == "}" || trimmed == "};" {
            return true
        }

        let codeSymbols = trimmed.filter { "{}[]();=<>\\|".contains($0) }.count
        let meaningfulCount = max(trimmed.filter { !$0.isWhitespace }.count, 1)
        return meaningfulCount >= 8 && Double(codeSymbols) / Double(meaningfulCount) >= 0.18
    }

    private static func splitLongParagraph(_ paragraph: String, maximumLength: Int) -> [String] {
        var chunks: [String] = []
        var remainder = paragraph[...]

        while remainder.count > maximumLength {
            let provisionalEnd = remainder.index(remainder.startIndex, offsetBy: maximumLength)
            let searchRange = remainder.startIndex..<provisionalEnd
            let preferredEnd = remainder[searchRange].lastIndex(where: { ".!?。！？\n".contains($0) })
                .map { remainder.index(after: $0) }
                ?? remainder[searchRange].lastIndex(where: \.isWhitespace)
                ?? provisionalEnd

            let part = remainder[..<preferredEnd].trimmingCharacters(in: .whitespacesAndNewlines)
            if !part.isEmpty {
                chunks.append(String(part))
            }
            remainder = remainder[preferredEnd...].drop(while: \.isWhitespace)
        }

        let tail = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            chunks.append(String(tail))
        }
        return chunks
    }

    private static func merged(_ ranges: [NSRange]) -> [NSRange] {
        let sorted = ranges
            .filter { $0.location != NSNotFound && $0.length > 0 }
            .sorted {
                $0.location == $1.location
                    ? $0.length < $1.length
                    : $0.location < $1.location
            }

        guard var current = sorted.first else { return [] }
        var output: [NSRange] = []

        for range in sorted.dropFirst() {
            let currentEnd = NSMaxRange(current)
            if range.location <= currentEnd {
                current.length = max(currentEnd, NSMaxRange(range)) - current.location
            } else {
                output.append(current)
                current = range
            }
        }

        output.append(current)
        return output
    }
}
