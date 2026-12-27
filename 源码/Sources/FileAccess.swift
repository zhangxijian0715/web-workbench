import AppKit
import Foundation

/// 首次启动时申请桌面、文稿、下载等目录的访问权限，之后启动时不再弹窗。
enum FileAccess {
    private static var marker: URL {
        AppLog.stateDirectory.appendingPathComponent("authorization.completed")
    }

    private static let folders: [FileManager.SearchPathDirectory] = [
        .desktopDirectory, .documentDirectory, .downloadsDirectory,
        .picturesDirectory, .moviesDirectory, .musicDirectory,
    ]

    static func prepareOnLaunch() {
        if FileManager.default.fileExists(atPath: marker.path) {
            _ = probe()
            return
        }

        UI.activate()
        let alert = NSAlert()
        alert.messageText = "允许网页工作台访问文件"
        alert.informativeText = "接下来系统会请求桌面、文稿、下载、图片、影片和音乐目录的访问权限，点允许即可。"
        alert.addButton(withTitle: "允许")
        alert.addButton(withTitle: "稍后")
        let response = alert.runModal()
        UI.deactivate()

        if response == .alertFirstButtonReturn {
            let denied = probe()
            writeMarker()
            if denied { promptSettings() }
        } else {
            writeMarker()
        }
    }

    static func reauthorize() {
        let denied = probe()
        writeMarker()
        if denied {
            promptSettings()
        } else {
            UI.alert(.informational, title: "文件访问授权已检查",
                     text: "如果系统仍提示无法读取文件，请在系统设置中确认网页工作台的文件夹权限。",
                     buttons: ["好"])
        }
    }

    /// 逐个读取系统目录，触发系统的权限询问。返回是否仍有目录无法读取。
    private static func probe() -> Bool {
        var denied = false
        for folder in folders {
            guard let url = FileManager.default.urls(for: folder, in: .userDomainMask).first else { continue }
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
            } catch {
                denied = true
            }
        }
        return denied
    }

    private static func writeMarker() {
        let formatter = ISO8601DateFormatter()
        let content = "version=3\nfolders=v3\nsource=native\ncompleted_at=\(formatter.string(from: Date()))\n"
        try? content.write(to: marker, atomically: true, encoding: .utf8)
    }

    private static func promptSettings() {
        let response = UI.alert(.warning, title: "部分文件夹尚未授权",
                                text: "请在系统设置中允许网页工作台访问桌面、文稿、下载、图片、影片和音乐目录。若仍无法读取其他位置，可继续授予完全磁盘访问权限。",
                                buttons: ["打开系统设置", "继续使用"])
        if response == .alertFirstButtonReturn {
            UI.openSystemSettings("Privacy_FilesAndFolders")
        }
    }
}
