import Foundation

/// 全局配置。只读取一次，之后缓存。
final class WorkbenchConfiguration {
    static let shared = WorkbenchConfiguration()

    let bundleIdentifier: String
    let port: UInt16
    let homeDirectory: URL
    let applicationSupport: URL
    let mirrorDirectory: URL
    let logFile: URL
    let stateFile: URL
    let injectThreeIntercept: Bool

    /// 以下策略允许在设置窗口中切换，每次使用时从 UserDefaults 读取。
    var serverEngine: ServerEngine {
        ServerEngine(rawValue: UserDefaults.standard.string(forKey: "server.engine") ?? "") ?? .networkFramework
    }

    var openStrategy: OpenStrategy {
        OpenStrategy(rawValue: UserDefaults.standard.string(forKey: "open.strategy") ?? "") ?? .alertThenFirefox
    }

    var tagReader: TagReaderKind {
        TagReaderKind(rawValue: UserDefaults.standard.string(forKey: "tags.reader") ?? "") ?? .extendedAttributes
    }

    enum ServerEngine: String {
        case networkFramework
        case bsdSocket
    }

    enum OpenStrategy: String {
        case alertThenFirefox
        case notificationThenFirefox
        case alwaysPrompt
    }

    enum TagReaderKind: String {
        case extendedAttributes
        case metadataItem
    }

    private init() {
        let defaults = UserDefaults.standard
        bundleIdentifier = Bundle.main.bundleIdentifier ?? "local.web-workbench.v2"
        let savedPort = defaults.integer(forKey: "server.port")
        port = savedPort > 0 ? UInt16(savedPort) : 8765

        homeDirectory = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        applicationSupport = RuntimePaths.applicationSupport()
        mirrorDirectory = applicationSupport.appendingPathComponent("ThreeMirror", isDirectory: true)
        logFile = applicationSupport.appendingPathComponent("workbench.log")
        stateFile = applicationSupport.appendingPathComponent("state.json")

        injectThreeIntercept = defaults.object(forKey: "three.inject") as? Bool ?? true

        RuntimePaths.ensureDirectory(applicationSupport)
        RuntimePaths.ensureDirectory(mirrorDirectory)
    }

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }
}

enum RuntimePaths {
    static func applicationSupport() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("网页工作台", isDirectory: true)
    }

    static func ensureDirectory(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    static func resourceURL(_ name: String) -> URL? {
        if let override = ProcessInfo.processInfo.environment["WEBWORKBENCH_WEB_DIR"], !override.isEmpty {
            let candidate = URL(fileURLWithPath: override, isDirectory: true).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "web")
            ?? Bundle.main.url(forResource: name, withExtension: nil)
            ?? Bundle.main.resourceURL?
                .appendingPathComponent("web", isDirectory: true)
                .appendingPathComponent(name)
    }

    static func resourceText(_ name: String) -> String {
        guard let url = resourceURL(name), let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }
        return text
    }
}
