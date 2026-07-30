import SwiftUI
import Translation

struct TranslatorView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(minWidth: 620, idealWidth: 760, minHeight: 520, idealHeight: 780)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(.dark)
        .translationTask(model.translationConfiguration) { session in
            await model.performTranslation(using: session)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "character.book.closed.fill")
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.documentTitle)
                    .font(.headline)
                    .lineLimit(1)
                Text(model.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if model.isBusy {
                ProgressView()
                    .controlSize(.small)
            } else if model.isLoadingTargetLanguages {
                ProgressView()
                    .controlSize(.mini)
            }

            targetLanguagePicker

            Button {
                model.translateCurrentDocumentation()
            } label: {
                Label("重新翻译", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .help("重新读取并翻译当前 Xcode 文档（⌥⌘T）")
            .disabled(model.isBusy)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .welcome:
            welcome
        case .reading:
            loading(title: "正在读取文档", detail: "请保持 Xcode 文档窗口打开")
        case .translating:
            translationContent
        case .completed:
            translationContent
        case .failed:
            failure
        }
    }

    private var welcome: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "text.bubble.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)

            VStack(spacing: 8) {
                Text("让 Xcode 文档说你的语言")
                    .font(.title2.bold())
                Text("在 Xcode 的 Developer Documentation 中打开任意页面，\n点击正文，然后按下 ⌥⌘T。")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }

            Button("翻译当前文档") {
                model.translateCurrentDocumentation()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Text("选择目标语言后，由 macOS 在设备端完成翻译，并保护代码与 API 名称。")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(28)
    }

    private func loading(title: String, detail: String) -> some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView()
                .controlSize(.large)
            Text(title)
                .font(.headline)
            Text(detail)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var translationContent: some View {
        VStack(spacing: 0) {
            if model.phase == .translating {
                ProgressView(value: model.progress)
                    .progressViewStyle(.linear)
            }

            Picker("显示内容", selection: $model.showsOriginal) {
                Text(model.selectedTargetLanguage.nativeName).tag(false)
                Text("英文原文").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 250)
            .padding(.vertical, 12)

            Divider()

            Group {
                if let displayedHTML {
                    RichDocumentView(
                        html: displayedHTML,
                        baseURL: model.documentBaseURL
                    )
                } else {
                    ScrollView {
                        Text(displayedText)
                            .font(.system(size: 15.5))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(20)
                    }
                }
            }
            .overlay {
                if model.phase == .translating,
                   model.translatedText.isEmpty,
                   !model.showsOriginal {
                    loading(title: "正在准备系统翻译", detail: "首次使用可能需要下载语言包")
                        .background(.regularMaterial)
                }
            }
        }
    }

    private var displayedText: String {
        if model.showsOriginal {
            return model.originalText
        }
        return model.translatedText.isEmpty ? " " : model.translatedText
    }

    private var displayedHTML: String? {
        if model.showsOriginal {
            return model.originalHTML
        }
        return model.translatedHTML ?? model.originalHTML
    }

    private var failure: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "exclamationmark.bubble.fill")
                .font(.system(size: 48))
                .foregroundStyle(.orange)
            Text("还差一步")
                .font(.title2.bold())
            Text(model.errorMessage() ?? "无法读取当前文档。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 390)

            if model.errorMessage()?.contains("辅助功能") == true {
                Button("打开辅助功能设置") {
                    model.openAccessibilitySettings()
                }
                .buttonStyle(.borderedProminent)
            }

            Button("重试") {
                model.translateCurrentDocumentation()
            }
            .disabled(model.isBusy)
            Spacer()
        }
        .padding(28)
    }

    private var footer: some View {
        HStack {
            Label("端侧翻译", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                model.copyTranslation()
            } label: {
                Label(
                    "复制\(model.selectedTargetLanguage.localizedName)",
                    systemImage: "doc.on.doc"
                )
            }
            .disabled(model.translatedText.isEmpty)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
    }

    private var targetLanguagePicker: some View {
        Picker(
            "目标语言",
            selection: Binding(
                get: { model.targetLanguageIdentifier },
                set: { model.selectTargetLanguage($0) }
            )
        ) {
            ForEach(model.targetLanguages) { language in
                Text(language.menuLabel).tag(language.id)
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: 190)
        .help("选择文档翻译的目标语言")
        .disabled(model.isBusy)
    }
}
