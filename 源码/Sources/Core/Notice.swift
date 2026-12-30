import AppKit
import Foundation

/// 统一的弹窗提示。备选：NoticeToast（右下角浮动提示）。
enum Notice {
    static func show(title: String, message: String, style: NSAlert.Style = .informational) {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = message
            alert.alertStyle = style
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    /// 同步确认框，必须在主线程调用。
    @discardableResult
    static func confirm(title: String, message: String, confirm: String, cancel: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: cancel)
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// 轻量浮动提示，不阻塞操作。
final class NoticeToast: NSObject {
    private static var window: NSWindow?

    static func show(_ text: String, duration: TimeInterval = 3) {
        DispatchQueue.main.async {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 56),
                               styleMask: [.nonactivatingPanel, .borderless],
                               backing: .buffered, defer: false)
            panel.isFloatingPanel = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true

            let effect = NSVisualEffectView(frame: panel.contentView!.bounds)
            effect.material = .hudWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 10
            effect.layer?.masksToBounds = true
            let label = NSTextField(labelWithString: text)
            label.textColor = .labelColor
            label.alignment = .center
            label.frame = effect.bounds
            label.autoresizingMask = [.width, .height]
            effect.addSubview(label)
            panel.contentView = effect

            if let screen = NSScreen.main {
                let frame = screen.visibleFrame
                panel.setFrameOrigin(NSPoint(x: frame.maxX - 300, y: frame.minY + 40))
            }
            window = panel
            panel.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                panel.orderOut(nil)
                window = nil
            }
        }
    }
}
