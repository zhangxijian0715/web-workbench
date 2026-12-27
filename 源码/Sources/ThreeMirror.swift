import AppKit
import Foundation

/// Three.js 离线镜像以管理员身份在终端里运行，这里只负责打开终端和发送停止请求。
final class ThreeMirror {
    private var root: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ThreeJs", isDirectory: true)
    }

    private var pidFile: URL {
        root.appendingPathComponent("state/server.pid")
    }

    private var stopRequest: URL {
        root.appendingPathComponent("state/stop.request")
    }

    var isRunning: Bool {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    func start() {
        if isRunning {
            AppLog.write("信息", "Three.js 镜像已在运行")
            return
        }
        guard let python = PythonLocator.executable,
              let script = RuntimeResources.mirrorScript(),
              FileManager.default.fileExists(atPath: script.path) else {
            UI.alert(.warning, title: "无法启动 Three.js 镜像", text: "找不到 python3 或镜像脚本 threejs_offline.py。请完全退出网页工作台后重新打开，或重新安装。", buttons: ["好"])
            return
        }

        let command = "sudo '\(python)' '\(script.path)'"
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "tell application \"Terminal\"\nactivate\ndo script \"\(escaped)\"\nend tell"

        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            UI.alert(.warning, title: "无法打开终端",
                     text: "启动 Three.js 镜像需要在终端里输入管理员密码。请在系统设置中允许网页工作台控制终端。\n\(error[NSAppleScript.errorBriefMessage] as? String ?? "")",
                     buttons: ["好"])
            return
        }
        AppLog.write("成功", "已在终端启动 Three.js 离线镜像")
    }

    func stop() {
        guard isRunning else { return }
        try? FileManager.default.createDirectory(at: stopRequest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? "stop".write(to: stopRequest, atomically: true, encoding: .utf8)
        AppLog.write("信息", "已请求停止 Three.js 镜像，几秒内生效")
    }
}
