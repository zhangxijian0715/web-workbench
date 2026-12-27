import AppKit

/// 弹窗前切换为普通应用，结束后回到菜单栏模式，保证窗口能显示在最前面。
enum UI {
    static func activate() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func deactivate() {
        NSApp.setActivationPolicy(.accessory)
    }

    @discardableResult
    static func alert(_ style: NSAlert.Style, title: String, text: String, buttons: [String]) -> NSApplication.ModalResponse {
        activate()
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { _ = alert.addButton(withTitle: $0) }
        let response = alert.runModal()
        deactivate()
        return response
    }

    static func openSystemSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
            NSWorkspace.shared.open(url)
        }
    }
}
