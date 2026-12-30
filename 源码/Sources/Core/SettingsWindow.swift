import AppKit
import SwiftUI

/// 菜单栏“设置”弹出的独立配置窗口。
final class SettingsWindowController: NSObject {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hosting = NSHostingController(rootView: SettingsView())
        let window = NSWindow(contentViewController: hosting)
        window.title = "网页工作台设置"
        window.setContentSize(NSSize(width: 480, height: 560))
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SettingsView: View {
    private let context = WorkbenchContext.shared

    @AppStorage("palette") private var palette = "hue"
    @AppStorage("home.render") private var homeRender = "static"
    @AppStorage("server.engine") private var serverEngine = "networkFramework"
    @AppStorage("tags.reader") private var tagReader = "extendedAttributes"
    @AppStorage("open.strategy") private var openStrategy = "alertThenFirefox"

    var body: some View {
        Form {
            Section("主页配色") {
                optionPicker(selection: $palette, options: [
                    ("hue", "按年内第几天在色相环取色"),
                    ("weekday", "按星期使用固定色板"),
                    ("hash", "按日期哈希随机选色")
                ])
            }

            Section("主页渲染") {
                optionPicker(selection: $homeRender, options: [
                    ("static", "静态页面，前端请求接口"),
                    ("server", "服务端直接渲染 HTML")
                ])
            }

            Section("本地服务引擎") {
                optionPicker(selection: $serverEngine, options: [
                    ("networkFramework", "系统网络框架"),
                    ("bsdSocket", "BSD Socket 备用实现")
                ])
                Text("切换后自动重启本地服务。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("文件标签读取") {
                optionPicker(selection: $tagReader, options: [
                    ("extendedAttributes", "扩展属性"),
                    ("metadataItem", "元数据查询")
                ])
            }

            Section("HTML 文件打开方式") {
                optionPicker(selection: $openStrategy, options: [
                    ("alertThenFirefox", "弹窗确认后打开"),
                    ("notificationThenFirefox", "通知提示后直接打开"),
                    ("alwaysPrompt", "每次都询问")
                ])
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(width: 440)
        .onChange(of: serverEngine) { _ in
            if context.isServerRunning { context.restartServer() }
        }
    }

    @ViewBuilder
    private func optionPicker(selection: Binding<String>, options: [(value: String, label: String)]) -> some View {
        Picker("", selection: selection) {
            ForEach(options, id: \.value) { option in
                Text(option.label).tag(option.value)
            }
        }
        .labelsHidden()
        .pickerStyle(.radioGroup)
        .padding(.vertical, 2)
    }
}
