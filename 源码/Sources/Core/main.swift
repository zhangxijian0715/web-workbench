// 入口。启动方式：
// 1. 直接启动：进入菜单栏模式
// 2. --set-html-handler：注册为 HTML 默认打开方式后退出
// 3. --uninstall-handler：取消默认打开方式
// 4. --open <path>：双击 HTML 文件时由系统传入
// 5. --probe-server：检测本地服务是否在运行

import AppKit
import Foundation

enum LaunchMode {
    case menuBar
    case setHandler
    case uninstallHandler
    case probe
    case selfTest
    case openFile(String)
}

func resolveLaunchMode(_ arguments: [String]) -> LaunchMode {
    if arguments.contains("--set-html-handler") {
        return .setHandler
    }
    if arguments.contains("--uninstall-handler") {
        return .uninstallHandler
    }
    if arguments.contains("--probe-server") {
        return .probe
    }
    if arguments.contains("--selftest") {
        return .selfTest
    }
    if let index = arguments.firstIndex(of: "--open"), index + 1 < arguments.count {
        return .openFile(arguments[index + 1])
    }
    let htmlArguments = arguments.dropFirst().filter {
        let lower = $0.lowercased()
        return lower.hasSuffix(".html") || lower.hasSuffix(".htm") || lower.hasSuffix(".xhtml")
    }
    if let first = htmlArguments.first {
        return .openFile(first)
    }
    return .menuBar
}

switch resolveLaunchMode(CommandLine.arguments) {
case .setHandler:
    DefaultHandlerRegistrar.registerAll()
    DefaultHandlerWorkspaceRegistrar.registerAll()
    FileOpenNotifier.post(title: "网页工作台", body: "已设为 HTML 文件的默认打开方式")
    exit(0)
case .uninstallHandler:
    DefaultHandlerRegistrar.clearAll()
    FileOpenNotifier.post(title: "网页工作台", body: "已取消 HTML 默认打开方式")
    exit(0)
case .selfTest:
    exit(SelfTest.runAll())
case .probe:
    let running = WorkbenchProbe.isServerRunning()
    print(running ? "running" : "stopped")
    exit(running ? 0 : 1)
case .openFile(let path):
    FileOpenApplication(fileURL: URL(fileURLWithPath: path)).run()
case .menuBar:
    MenuBarApplication().run()
}
