import AppKit
import CoreServices
import Foundation
import UniformTypeIdentifiers

/// 方案 A：Launch Services API，把本 App 设为 HTML 默认打开方式。
enum DefaultHandlerRegistrar {
    static let contentTypes = ["public.html", "public.xhtml", "public.php"]

    static func registerAll() {
        let bundleID = (Bundle.main.bundleIdentifier ?? "local.web-workbench.v2") as CFString
        for type in contentTypes {
            LSSetDefaultRoleHandlerForContentType(type as CFString, .all, bundleID)
            LSSetDefaultRoleHandlerForContentType(type as CFString, .viewer, bundleID)
            LSSetDefaultRoleHandlerForContentType(type as CFString, .editor, bundleID)
        }
        AppLog.info("default handler registered for html")
    }

    static func clearAll() {
        // Launch Services 没有公开的“清除默认程序”接口，这里仅做记录。
        // 需要恢复时，可在 Finder 里对 HTML 文件选择“显示简介”并更改“打开方式”。
        AppLog.info("clear default handler: use Finder to reset the default application")
    }

    static func currentHandler() -> String? {
        guard let handler = LSCopyDefaultRoleHandlerForContentType("public.html" as CFString, .all) else { return nil }
        return handler.takeRetainedValue() as String
    }

    static func isDefault() -> Bool {
        currentHandler() == Bundle.main.bundleIdentifier
    }
}

/// 方案 B：NSWorkspace.setDefaultApplication（macOS 12 及以上）。
enum DefaultHandlerWorkspaceRegistrar {
    static func registerAll() {
        let bundleURL = Bundle.main.bundleURL
        let types: [UTType] = [.html, UTType("public.xhtml")].compactMap { $0 }
        for type in types {
            NSWorkspace.shared.setDefaultApplication(at: bundleURL, toOpen: type) { error in
                if let error {
                    AppLog.warn("workspace default application failed: \(error.localizedDescription)")
                }
            }
        }
    }
}

/// 找到 Firefox。
enum FirefoxLauncher {
    static let bundleIdentifiers = [
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "org.mozilla.firefox.framework"
    ]

    static func firefoxURL() -> URL? {
        let workspace = NSWorkspace.shared
        for identifier in bundleIdentifiers {
            if let url = workspace.urlForApplication(withBundleIdentifier: identifier) { return url }
        }
        for path in ["/Applications/Firefox.app", "~/Applications/Firefox.app"] {
            let expanded = NSString(string: path).expandingTildeInPath
            if FileManager.default.fileExists(atPath: expanded) { return URL(fileURLWithPath: expanded) }
        }
        return nil
    }

    static func isInstalled() -> Bool { firefoxURL() != nil }

    /// 用 Firefox 打开文件。
    static func open(_ url: URL) {
        guard let app = firefoxURL() else {
            NSWorkspace.shared.open(url)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration) { _, error in
            if let error {
                AppLog.error("firefox open failed: \(error.localizedDescription)")
                NSWorkspace.shared.open(url)
            }
        }
    }

    static func open(_ url: URL, completion: @escaping (Bool) -> Void) {
        guard let app = firefoxURL() else {
            NSWorkspace.shared.open(url)
            completion(true)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            completion(error == nil)
        }
    }
}
