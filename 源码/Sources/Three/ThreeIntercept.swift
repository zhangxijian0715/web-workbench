import Foundation

/// 全局在线开关。服务端用它决定注入什么，客户端用它决定是否改写地址。
final class ThreeOfflineSwitch {
    static let shared = ThreeOfflineSwitch()
    private let lock = NSLock()
    private(set) var isOnline = true
    private(set) var mirrorController: ThreeMirrorController?

    func setOnline(_ online: Bool) {
        lock.lock()
        isOnline = online
        lock.unlock()
        if online {
            AppLog.info("three intercept: online mode")
        } else {
            AppLog.info("three intercept: offline mode, using local mirror")
        }
    }

    func attach(_ controller: ThreeMirrorController) {
        lock.lock()
        mirrorController = controller
        lock.unlock()
    }

    var mirror: ThreeMirrorController? {
        lock.lock()
        defer { lock.unlock() }
        return mirrorController
    }

    /// 重写表：远程地址 -> 本地地址。只在有镜像文件时出现。
    func rewriteTable() -> [[String: String]] {
        guard let mirror else { return [] }
        var table: [[String: String]] = []
        let entries = mirror.manifest.entries.values.sorted { $0.remote < $1.remote }
        for entry in entries {
            guard let remote = URL(string: entry.remote), let local = mirror.mirrorAddress(for: remote) else { continue }
            table.append(["remote": entry.remote, "local": local, "version": entry.version ?? ""])
        }
        return table
    }
}

/// 向经本地服务打开的 HTML 注入拦截脚本。
enum HTMLInjector {
    static let marker = "<!--web-workbench-three-intercept-->"

    static func inject(_ html: String, online: Bool, mapJSON: String = "[]", force: Bool = false) -> String {
        guard force || online == false || mapJSON != "[]" else { return html }
        guard html.contains(marker) == false else { return html }
        let script = """
        \(marker)<script>window.__THREE_MAP=\(mapJSON);window.__THREE_ONLINE=\(online ? "true" : "false");</script><script src="/__three/intercept.js"></script>
        """
        let pattern = try! NSRegularExpression(pattern: #"<head[^>]*>"#, options: [.caseInsensitive])
        if let match = pattern.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let range = Range(match.range, in: html) {
            return insert(html, script, at: range.upperBound)
        }
        if let body = html.range(of: "<body", options: .caseInsensitive) {
            return insert(html, script, at: body.lowerBound)
        }
        return script + html
    }

    private static func insert(_ html: String, _ script: String, at index: String.Index) -> String {
        var result = html
        result.insert(contentsOf: script, at: index)
        return result
    }

    /// 注入 importmap（备选）：当页面没有 importmap 且引用了裸的 "three" 时使用。
    static func injectImportMap(_ html: String, threeURL: String, addonsURL: String?) -> String {
        guard html.contains("importmap") == false else { return html }
        var imports: [String: String] = ["three": threeURL]
        if let addonsURL { imports["three/addons/"] = addonsURL }
        guard let data = try? JSONSerialization.data(withJSONObject: ["imports": imports], options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return html }
        let tag = "<script type=\"importmap\">\(json)</script>"
        guard let range = html.range(of: "<head>") ?? html.range(of: "<head ", options: .caseInsensitive) else { return html }
        return insert(html, tag, at: range.upperBound)
    }
}
