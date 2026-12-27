import AppKit
import Foundation

/// 同一个文件的重复打开事件只在很短时间内忽略，避免 Finder 一次操作触发多次回调；
/// 超过窗口后再次双击仍会正常处理。
struct RecentOpenGuard {
    private var records: [String: Date] = [:]
    private let window: TimeInterval

    init(window: TimeInterval = 1.5) {
        self.window = window
    }

    mutating func allow(_ path: String, now: Date = Date()) -> Bool {
        records = records.filter { now.timeIntervalSince($0.value) < window }
        if let last = records[path], now.timeIntervalSince(last) < window {
            return false
        }
        records[path] = now
        return true
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let server = FileServer()
    private let mirror = ThreeMirror()
    private var openGuard = RecentOpenGuard()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        if let button = statusItem.button,
           let path = Bundle.main.path(forResource: "StatusIcon", ofType: "png"),
           let image = NSImage(contentsOfFile: path) {
            image.size = NSSize(width: 20, height: 20)
            image.isTemplate = true
            button.image = image
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        RuntimeResources.prepare()
        FileAccess.prepareOnLaunch()
        AppLog.write("信息", "网页工作台已打开，文件服务保持停止")
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard HTMLInspector.isHTML(url), openGuard.allow(url.path) else { continue }

            switch HTMLInspector.inspect(url) {
            case .safe:
                openInFirefox([url])
            case .needsServer(let reasons):
                askToOpenInWorkbench(url, reasons: reasons)
            case .unreadable:
                showUnreadable(url)
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        server.stop()
        mirror.stop()
        AppLog.write("信息", "网页工作台已退出")
        return .terminateNow
    }

    // MARK: - 打开网页

    private func askToOpenInWorkbench(_ url: URL, reasons: [String]) {
        let response = UI.alert(
            .warning,
            title: "这个网页需要本地 HTTP 服务",
            text: "\(url.lastPathComponent)\n\(reasons.joined(separator: "、"))",
            buttons: ["打开文件浏览器", "仍用 Firefox", "取消"]
        )
        switch response {
        case .alertFirstButtonReturn:
            startServerThenOpen(url)
        case .alertSecondButtonReturn:
            openInFirefox([url])
        default:
            break
        }
    }

    private func showUnreadable(_ url: URL) {
        let response = UI.alert(.warning, title: "无法读取这个网页", text: url.path, buttons: ["用 Firefox 打开", "取消"])
        if response == .alertFirstButtonReturn {
            openInFirefox([url])
        }
    }

    private func startServerThenOpen(_ url: URL) {
        guard url.path.hasPrefix(NSHomeDirectory() + "/") else {
            openInFirefox([url])
            return
        }

        server.start { [weak self] started in
            guard let self else { return }
            if started, let target = self.server.browserURL(for: url) {
                NSWorkspace.shared.open(target)
            } else {
                self.showStartFailure(url)
            }
        }
    }

    private func showStartFailure(_ url: URL) {
        let response = UI.alert(.warning, title: "文件服务未能启动",
                                text: "可以先查看日志，或直接用 Firefox 打开这个文件。",
                                buttons: ["仍用 Firefox", "取消"])
        if response == .alertFirstButtonReturn {
            openInFirefox([url])
        }
    }

    private func openInFirefox(_ urls: [URL]) {
        let firefox = URL(fileURLWithPath: "/Applications/Firefox.app")
        guard FileManager.default.fileExists(atPath: firefox.path) else {
            urls.forEach { NSWorkspace.shared.open($0) }
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: firefox, configuration: configuration)
    }

    // MARK: - 菜单动作

    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? String else { return }

        switch command {
        case "start":
            server.start { _ in }
        case "stop":
            server.stop()
        case "logs":
            showLogs()
        case "authorize":
            FileAccess.reauthorize()
        case "mirror-start":
            mirror.start()
        case "mirror-stop":
            mirror.stop()
        case "quit":
            NSApp.terminate(nil)
        default:
            break
        }
    }

    private func showLogs() {
        if let url = server.logsURL {
            NSWorkspace.shared.open(url)
        } else if FileManager.default.fileExists(atPath: AppLog.file.path) {
            let configuration = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([AppLog.file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: configuration)
        } else {
            UI.alert(.informational, title: "暂无日志", text: "当前没有可查看的日志。", buttons: ["好"])
        }
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        add(menu, "网页工作台 v\(version)")
        menu.addItem(.separator())
        add(menu, server.isRunning ? "文件服务：运行中（端口 \(server.port)）" : "文件服务：未运行")
        add(menu, mirror.isRunning ? "Three.js 镜像：运行中" : "Three.js 镜像：未运行")
        menu.addItem(.separator())
        add(menu, server.isRunning ? "停止文件服务" : "启动文件服务", command: server.isRunning ? "stop" : "start")
        add(menu, mirror.isRunning ? "停止 Three.js 镜像" : "启动 Three.js 镜像", command: mirror.isRunning ? "mirror-stop" : "mirror-start")
        add(menu, "查看日志", command: "logs")
        menu.addItem(.separator())
        add(menu, "文件访问授权", command: "authorize")
        menu.addItem(.separator())
        add(menu, "退出", command: "quit")
    }

    private func add(_ menu: NSMenu, _ title: String, command: String? = nil) {
        let item = NSMenuItem(title: title, action: command == nil ? nil : #selector(menuAction(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = command
        item.isEnabled = command != nil
        menu.addItem(item)
    }
}
