import Foundation

public struct PreparedDeveloperTranslation: Equatable, Sendable {
    public let sourceText: String
    public let preparedText: String
    public let replacements: [String: String]
    public let isFullyProtected: Bool

    public func finalized(
        with translation: String,
        targetLanguage: String = "zh-Hans"
    ) -> String {
        if isFullyProtected {
            return sourceText
        }

        var restored = translation
        for (token, original) in replacements {
            restored = restored.replacingOccurrences(of: token, with: original)
            restored = restored.replacingOccurrences(
                of: token,
                with: original,
                options: [.caseInsensitive]
            )
        }
        guard DeveloperTranslationProcessor.usesSimplifiedChineseGlossary(
            targetLanguage
        ) else {
            return restored
        }
        return DeveloperTranslationProcessor.polish(
            source: sourceText,
            translation: restored
        )
    }
}

public enum DeveloperTranslationProcessor {
    private struct ContextualRule {
        let sourcePattern: String
        let targetReplacements: [(String, String)]
    }

    private static let exactTranslations: [String: String] = [
        "framework": "框架",
        "overview": "概述",
        "topics": "主题",
        "essentials": "基础知识",
        "app structure": "App 结构",
        "user interface": "用户界面",
        "user interactions": "用户交互",
        "graphics, drawing, color, and printing": "图形、绘制、颜色与打印",
        "text": "文本",
        "deprecated": "已弃用",
        "reference": "参考",
        "animation": "动画",
        "cocoa bindings": "Cocoa 绑定",
        "view management": "视图管理",
        "view layout": "视图布局",
        "appearance customization": "外观自定义",
        "windows, panels, and screens": "窗口、面板与屏幕",
        "sound, speech, and haptics": "声音、语音与触觉反馈",
        "mouse, keyboard, and trackpad": "鼠标、键盘与触控板",
        "menus, cursors, and the dock": "菜单、光标与 Dock",
        "drag and drop": "拖放",
        "images and pdf": "图像与 PDF",
        "drawing": "绘制",
        "color": "颜色",
        "printing": "打印",
        "text display": "文本显示",
        "fonts": "字体",
        "constants": "常量",
        "data types": "数据类型",
        "macros": "宏",
        "writing tools": "写作工具",
        "resource management": "资源管理",
        "app extensions": "App 扩展",
        "documents, data, and pasteboard": "文档、数据与粘贴板",
        "adopting liquid glass": "采用液态玻璃设计",
        "protecting the user's privacy": "保护用户隐私",
        "porting your macos apps to apple silicon": "将 macOS App 移植到 Apple 芯片"
    ]

    private static let contextualRules: [ContextualRule] = [
        ContextualRule(
            sourcePattern: #"\bviews?\b"#,
            targetReplacements: [("查看", "视图")]
        ),
        ContextualRule(
            sourcePattern: #"\bbindings?\b"#,
            targetReplacements: [("结合", "绑定")]
        ),
        ContextualRule(
            sourcePattern: #"\banimations?\b"#,
            targetReplacements: [("卡通制作", "动画")]
        ),
        ContextualRule(
            sourcePattern: #"\bhaptics?\b"#,
            targetReplacements: [("感觉学", "触觉反馈"), ("感学", "触觉反馈")]
        ),
        ContextualRule(
            sourcePattern: #"\bconstants?\b"#,
            targetReplacements: [("常数", "常量")]
        ),
        ContextualRule(
            sourcePattern: #"\bclosures?\b"#,
            targetReplacements: [("关闭", "闭包")]
        ),
        ContextualRule(
            sourcePattern: #"\bdelegates?\b"#,
            targetReplacements: [("代表", "代理")]
        ),
        ContextualRule(
            sourcePattern: #"\bprotocols?\b"#,
            targetReplacements: [("议定书", "协议")]
        ),
        ContextualRule(
            sourcePattern: #"\bproperties?\b"#,
            targetReplacements: [("财产", "属性")]
        ),
        ContextualRule(
            sourcePattern: #"\barguments?\b"#,
            targetReplacements: [("论点", "实参")]
        ),
        ContextualRule(
            sourcePattern: #"\baccessibility\b|\baccessible\b"#,
            targetReplacements: [
                ("可访问性", "辅助功能"),
                ("易接近", "辅助功能"),
                ("可访问的", "支持辅助功能的")
            ]
        ),
        ContextualRule(
            sourcePattern: #"\blive activit(?:y|ies)\b"#,
            targetReplacements: [("现场活动", "实时活动")]
        ),
        ContextualRule(
            sourcePattern: #"\bdynamic island\b"#,
            targetReplacements: [("动态岛", "灵动岛")]
        ),
        ContextualRule(
            sourcePattern: #"\bliquid glass\b"#,
            targetReplacements: [("液体玻璃", "液态玻璃")]
        ),
        ContextualRule(
            sourcePattern: #"\bapple silicon\b"#,
            targetReplacements: [("苹果硅", "Apple 芯片")]
        )
    ]

    public static func prepare(_ source: String) -> PreparedDeveloperTranslation {
        let ranges = DocumentTextProcessor.protectedRanges(in: source)
            .filter {
                $0.location != NSNotFound
                    && $0.length > 0
                    && NSMaxRange($0) <= (source as NSString).length
            }
            .sorted { $0.location < $1.location }

        guard !ranges.isEmpty else {
            return PreparedDeveloperTranslation(
                sourceText: source,
                preparedText: source,
                replacements: [:],
                isFullyProtected: false
            )
        }

        let sourceString = source as NSString
        let mutable = NSMutableString(string: source)
        var replacements: [String: String] = [:]

        for (index, range) in ranges.enumerated().reversed() {
            let token = "__XCDOC_TERM_\(index)__"
            replacements[token] = sourceString.substring(with: range)
            mutable.replaceCharacters(in: range, with: token)
        }

        let unprotected = NSMutableString(string: source)
        for range in ranges.reversed() {
            unprotected.replaceCharacters(in: range, with: "")
        }

        return PreparedDeveloperTranslation(
            sourceText: source,
            preparedText: mutable as String,
            replacements: replacements,
            isFullyProtected: (unprotected as String)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
        )
    }

    public static func polish(source: String, translation: String) -> String {
        if let exact = exactTranslations[normalizedKey(source)] {
            return exact
        }

        var result = translation
        let sourceRange = NSRange(source.startIndex..<source.endIndex, in: source)
        for rule in contextualRules {
            guard let expression = try? NSRegularExpression(
                pattern: rule.sourcePattern,
                options: [.caseInsensitive]
            ), expression.firstMatch(in: source, range: sourceRange) != nil else {
                continue
            }
            for (machineTranslation, developerTerm) in rule.targetReplacements {
                result = result.replacingOccurrences(
                    of: machineTranslation,
                    with: developerTerm
                )
            }
        }
        return result
    }

    static func usesSimplifiedChineseGlossary(_ identifier: String) -> Bool {
        let normalized = identifier
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        return normalized == "zh"
            || normalized == "zh-hans"
            || normalized == "zh-cn"
    }

    private static func normalizedKey(_ text: String) -> String {
        text
            .replacingOccurrences(of: "’", with: "'")
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
