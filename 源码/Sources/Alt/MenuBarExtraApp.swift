import AppKit
import SwiftUI

/// 备选菜单栏实现：SwiftUI MenuBarExtra（需要 macOS 13 及以上）。
/// 使用方法：把 main.swift 里的 MenuBarApplication() 换成 MenuBarExtraApp.main()。
enum MenuBarExtraApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let context = WorkbenchContext.shared
        context.startServer()

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = Bundle.main.image(forResource: "StatusIcon")
            button.image?.size = NSSize(width: 18, height: 18)
        }
        let hosting = NSHostingView(rootView: MenuBarExtraRoot(context: context))
        hosting.frame = NSRect(x: 0, y: 0, width: 240, height: 320)
        buttonWrapper(statusItem, hosting)
        app.run()
    }

    private static func buttonWrapper(_ item: NSStatusItem, _ view: NSView) {
        item.button?.subviews.forEach { $0.removeFromSuperview() }
        view.frame = item.button?.bounds ?? .zero
        item.button?.addSubview(view)
    }
}

struct MenuBarExtraRoot: View {
    @ObservedObject var model: MenuBarModel

    init(context: WorkbenchContext) {
        model = MenuBarModel(context: context)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.serverText).font(.headline)
            Text(model.networkText).font(.caption).foregroundColor(.secondary)
            Divider()
            Button("打开主页") { model.context.openHome() }
            Button("打开文件") { model.context.openFiles() }
            Button(model.serverRunning ? "停止本地服务" : "启动本地服务") { model.context.toggleServer() }
            Button("重新扫描 Three.js") { model.context.threeMirrorController.rescan() }
            Divider()
            Button("退出") { NSApp.terminate(nil) }
        }
        .padding()
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in
            model.refresh()
        }
    }
}

final class MenuBarModel: ObservableObject {
    let context: WorkbenchContext
    @Published var serverRunning = false
    @Published var online = true

    init(context: WorkbenchContext) {
        self.context = context
        refresh()
    }

    var serverText: String { serverRunning ? "本地服务运行中" : "本地服务未启动" }
    var networkText: String { online ? "网络正常" : "断网，使用本地镜像" }

    func refresh() {
        serverRunning = context.isServerRunning
        online = context.isOnline
    }
}
