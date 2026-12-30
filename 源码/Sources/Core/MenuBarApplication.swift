import AppKit
import Foundation

/// 菜单栏应用主体（AppKit 版本）。
/// 备选实现见 Sources/Alt/MenuBarExtraApp.swift（SwiftUI MenuBarExtra）。
final class MenuBarApplication: NSObject, NSApplicationDelegate {
    private let context = WorkbenchContext.shared
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var serverItem: NSMenuItem!
    private var networkItem: NSMenuItem!
    private var mirrorItem: NSMenuItem!
    private var toggleItem: NSMenuItem!
    private let timer = DispatchSource.makeTimerSource(queue: .main)

    func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = self
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        buildMenu()
        context.statusChangeHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.refreshMenu() }
        }
        context.startServer()
        scheduleRefresh()
        AppLog.info("menu bar app launched")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        context.stopServer()
        return .terminateNow
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            OpenCoordinator.open(url, context: context)
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(named: "StatusIcon")
                ?? Bundle.main.image(forResource: "StatusIcon")
                ?? NSImage(systemSymbolName: "globe", accessibilityDescription: "网页工作台")
            button.image = image
            button.image?.size = NSSize(width: 18, height: 18)
            button.image?.isTemplate = false
            button.toolTip = "网页工作台"
        }
    }

    private func buildMenu() {
        menu = NSMenu()
        menu.delegate = self
        serverItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        serverItem.isEnabled = false
        networkItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        networkItem.isEnabled = false
        mirrorItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        mirrorItem.isEnabled = false
        menu.addItem(serverItem)
        menu.addItem(networkItem)
        menu.addItem(mirrorItem)
        menu.addItem(.separator())
        menu.addItem(shortcutItem("打开主页", #selector(openHome), "h"))
        menu.addItem(shortcutItem("打开文件", #selector(openFiles), "f"))
        toggleItem = shortcutItem("", #selector(toggleServer), "s")
        menu.addItem(toggleItem)
        menu.addItem(shortcutItem("重新扫描 Three.js", #selector(rescanThree), "r"))
        menu.addItem(.separator())
        menu.addItem(shortcutItem("设为 HTML 默认打开方式", #selector(setDefaultHandler), "d"))
        menu.addItem(shortcutItem("打开日志", #selector(openLog), "l"))
        menu.addItem(shortcutItem("打开数据目录", #selector(openSupport), "o"))
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.keyEquivalentModifierMask = [.command]
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quitItem.keyEquivalentModifierMask = [.command]
        menu.addItem(quitItem)
        statusItem.menu = menu
        refreshMenu()
    }

    /// 按 Apple 人机交互指南，菜单快捷键一律使用 Command 修饰键；
    /// 为避开系统的“隐藏”“打开”等保留组合，这里统一使用 Option-Command。
    private func shortcutItem(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = [.command, .option]
        return item
    }

    func refreshMenu() {
        let running = context.isServerRunning
        serverItem.title = running ? "本地服务运行中" : "本地服务未启动"
        networkItem.title = context.isOnline ? "网络正常" : "当前断网，Three.js 使用本地镜像"
        mirrorItem.title = context.threeMirrorController.statusText
        toggleItem.title = running ? "停止本地服务" : "启动本地服务"
    }

    private func scheduleRefresh() {
        timer.schedule(deadline: .now() + 60, repeating: 60)
        timer.setEventHandler { [weak self] in
            self?.refreshMenu()
        }
        timer.resume()
    }

    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func openHome() { context.openHome() }
    @objc private func openFiles() { context.openFiles() }
    @objc private func toggleServer() { context.toggleServer() }
    @objc private func rescanThree() {
        context.threeMirrorController.rescan()
        refreshMenu()
    }
    @objc private func setDefaultHandler() {
        DefaultHandlerRegistrar.registerAll()
        DefaultHandlerWorkspaceRegistrar.registerAll()
        Notice.show(title: "已设为默认打开方式", message: "之后双击 HTML 文件会由网页工作台判断如何打开。")
    }
    @objc private func openLog() { NSWorkspace.shared.open(context.configuration.logFile) }
    @objc private func openSupport() { NSWorkspace.shared.open(context.configuration.applicationSupport) }
    @objc private func quit() { NSApp.terminate(nil) }
}

extension MenuBarApplication: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        refreshMenu()
    }
}
