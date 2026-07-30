import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var statusItem: NSStatusItem?
    private var panel: NSPanel?
    private var hotKeyController: HotKeyController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureStatusItem()
        configurePanel()

        model.onPresent = { [weak self] in
            self?.showPanel()
        }
        hotKeyController = HotKeyController { [weak self] in
            self?.model.translateCurrentDocumentation()
        }

        showPanel()
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        showPanel()
        return true
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(
            systemSymbolName: "character.book.closed.fill",
            accessibilityDescription: "Xcode 文档翻译器"
        )

        let menu = NSMenu()
        let translateItem = NSMenuItem(
            title: "翻译当前 Xcode 文档    ⌥⌘T",
            action: #selector(translateCurrentDocument),
            keyEquivalent: ""
        )
        translateItem.target = self
        menu.addItem(translateItem)

        let showItem = NSMenuItem(
            title: "显示翻译窗口",
            action: #selector(showTranslationPanel),
            keyEquivalent: ""
        )
        showItem.target = self
        menu.addItem(showItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出",
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    private func configurePanel() {
        let hostingView = NSHostingView(rootView: TranslatorView(model: model))
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 780),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Xcode 文档翻译器"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = hostingView
        panel.minSize = NSSize(width: 620, height: 520)
        panel.setFrameAutosaveName("XcodeDocTranslatorPanel")

        if !panel.setFrameUsingName("XcodeDocTranslatorPanel") {
            positionPanel(panel)
        }
        self.panel = panel
    }

    private func positionPanel(_ panel: NSPanel) {
        guard let screen = NSScreen.main else {
            panel.center()
            return
        }
        let visible = screen.visibleFrame
        let origin = NSPoint(
            x: visible.maxX - panel.frame.width - 24,
            y: visible.midY - panel.frame.height / 2
        )
        panel.setFrameOrigin(origin)
    }

    private func showPanel() {
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func translateCurrentDocument() {
        model.translateCurrentDocumentation()
    }

    @objc private func showTranslationPanel() {
        showPanel()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
