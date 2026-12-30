import AppKit
import Foundation
import Network

/// 运行期共享状态：服务、镜像、网络状态。
final class WorkbenchContext {
    static let shared = WorkbenchContext()

    let configuration = WorkbenchConfiguration.shared
    let router: Router
    private(set) var server: HTTPServing?
    private(set) var isServerRunning = false
    let networkMonitor = NetworkMonitor()
    let threeMirrorController: ThreeMirrorController
    var statusChangeHandler: ((WorkbenchContext) -> Void)?

    private init() {
        threeMirrorController = ThreeMirrorController(mirrorDirectory: configuration.mirrorDirectory)
        ThreeOfflineSwitch.shared.attach(threeMirrorController)
        router = Router()
        RouteRegistrar.registerAll(on: router, context: self)
        networkMonitor.onChange = { [weak self] online in
            AppLog.info("network changed: \(online ? "online" : "offline")")
            ThreeOfflineSwitch.shared.setOnline(online)
            guard let self else { return }
            self.statusChangeHandler?(self)
        }
    }

    /// 唯一的在线状态来源：网络监测变化时写入 ThreeOfflineSwitch，所有路由从这里读取。
    var isOnline: Bool {
        ThreeOfflineSwitch.shared.isOnline
    }

    func startServer() {
        guard !isServerRunning else { return }
        let engine: HTTPServing
        switch configuration.serverEngine {
        case .networkFramework:
            engine = NWHTTPServer(port: configuration.port, router: router)
        case .bsdSocket:
            engine = BSDSocketHTTPServer(port: configuration.port, router: router)
        }
        do {
            try engine.start()
            server = engine
            isServerRunning = true
            AppLog.info("server started on port \(configuration.port) (\(configuration.serverEngine.rawValue))")
            ThreeOfflineSwitch.shared.setOnline(networkMonitor.isOnline)
            startThreeMirrorIfNeeded()
            SiteIconResolver.shared.prefetch(sites: Greeting.websiteShortcuts)
        } catch {
            AppLog.error("server failed: \(error)")
            Notice.show(title: "本地服务启动失败", message: "端口 \(configuration.port) 可能被占用。\n\(error.localizedDescription)")
        }
        statusChangeHandler?(self)
    }

    func stopServer() {
        server?.stop()
        server = nil
        isServerRunning = false
        threeMirrorController.stop()
        AppLog.info("server stopped")
        statusChangeHandler?(self)
    }

    func restartServer() {
        stopServer()
        startServer()
    }

    func toggleServer() {
        if isServerRunning { stopServer() } else { startServer() }
    }

    private func startThreeMirrorIfNeeded() {
        threeMirrorController.start()
    }

    func openHome() {
        let url = URL(string: "http://127.0.0.1:\(configuration.port)/")!
        NSWorkspace.shared.open(url)
    }

    func openFiles(path: String = "", select: String? = nil) {
        var components = URLComponents(string: "http://127.0.0.1:\(configuration.port)/files")!
        var items: [URLQueryItem] = []
        if !path.isEmpty { items.append(URLQueryItem(name: "path", value: path)) }
        if let select { items.append(URLQueryItem(name: "select", value: select)) }
        components.queryItems = items
        NSWorkspace.shared.open(components.url!)
    }

    /// 以本地服务打开某个 HTML 文件，并定位到它所在文件夹。
    func openFileThroughServer(_ url: URL) {
        guard let relative = PathResolver.relativePathFromHome(url) else {
            openFiles(path: "", select: nil)
            return
        }
        let folder = (relative as NSString).deletingLastPathComponent
        let file = (relative as NSString).lastPathComponent
        openFiles(path: folder, select: file)
    }

    /// 直接用本地服务地址打开文件（新标签页），适合“打开此网页”的场景。
    func openDocumentThroughServer(_ url: URL) {
        guard let relative = PathResolver.relativePathFromHome(url) else { return }
        let encoded = relative.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        let address = "http://127.0.0.1:\(configuration.port)/~/\(encoded)"
        NSWorkspace.shared.open(URL(string: address)!)
    }

    func statusDictionary() -> [String: Any] {
        [
            "server": isServerRunning,
            "online": isOnline,
            "port": Int(configuration.port),
            "three_mirror": threeMirrorController.statusDictionary(),
            "home": NSHomeDirectory()
        ]
    }
}
