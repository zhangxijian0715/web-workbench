import AppKit
import Foundation

/// 双击 HTML 文件时的应用主体（系统通过 open with 启动本 App）。
final class FileOpenApplication: NSObject, NSApplicationDelegate {
    private let fileURL: URL
    private let context = WorkbenchContext.shared

    init(fileURL: URL) {
        self.fileURL = fileURL
        super.init()
    }

    func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = self
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        OpenCoordinator.open(fileURL, context: context) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                NSApp.terminate(nil)
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            OpenCoordinator.open(url, context: context)
        }
    }
}

/// 决定如何打开一个 HTML 文件。
enum OpenCoordinator {
    static func open(_ url: URL, context: WorkbenchContext, completion: (() -> Void)? = nil) {
        let inspection = HTMLInspector().inspect(url: url)
        AppLog.info("open \(url.path): score \(inspection.score), verdict \(inspection.verdict.rawValue)")

        if inspection.needsServer == false {
            FirefoxLauncher.open(url)
            completion?()
            return
        }

        switch context.configuration.openStrategy {
        case .alertThenFirefox, .alwaysPrompt:
            prompt(url: url, inspection: inspection, context: context, completion: completion)
        case .notificationThenFirefox:
            notify(url: url, inspection: inspection, context: context)
            completion?()
        }
    }

    /// 弹窗：提示到 localhost 打开，或仍用 Firefox。
    private static func prompt(url: URL, inspection: HTMLInspection, context: WorkbenchContext, completion: (() -> Void)?) {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "这个网页需要本地服务"
            let name = url.lastPathComponent
            alert.informativeText = "\(name) 用到了 \(inspection.summary)。\n直接双击打开时浏览器会拦截这些功能，建议通过本地服务打开。"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "通过本地服务打开")
            alert.addButton(withTitle: "仍用 Firefox 打开")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                context.startServer()
                context.openDocumentThroughServer(url)
            } else {
                FirefoxLauncher.open(url)
            }
            completion?()
        }
    }

    /// 通知：不打断当前操作，点开通知后用本地服务打开。
    private static func notify(url: URL, inspection: HTMLInspection, context: WorkbenchContext) {
        FileOpenNotifier.post(title: "网页需要本地服务", body: "\(url.lastPathComponent) 用到了 \(inspection.summary)", userInfo: ["path": url.path])
        FileOpenNotifier.onAction = { path in
            if let path, let file = URL(string: path) {
                context.startServer()
                context.openDocumentThroughServer(file)
            }
        }
    }
}
