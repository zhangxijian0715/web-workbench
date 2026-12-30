import Foundation
import Network

/// 网络状态监测。方案 A：NWPathMonitor。
final class NetworkMonitor {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "local.web-workbench.network")
    private(set) var isOnline = true
    private(set) var isExpensive = false
    private(set) var hasResolved = false
    var onChange: ((Bool) -> Void)?
    /// 备选：主动探测（用于 NWPathMonitor 无法判断时）。
    var useActiveProbe = false

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let online = path.status == .satisfied
            self.isExpensive = path.isExpensive
            let changed = self.hasResolved && online != self.isOnline
            self.isOnline = online
            self.hasResolved = true
            if changed {
                self.onChange?(online)
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }

    /// 方案 B：向几个 CDN 发 HEAD 请求，全部失败才认为断网。
    static func activeProbe(timeout: TimeInterval = 3, completion: @escaping (Bool) -> Void) {
        let hosts = ["https://cdn.jsdelivr.net/npm/three/package.json", "https://unpkg.com/three/package.json"]
        let group = DispatchGroup()
        let lock = NSLock()
        var success = false
        let session = URLSession(configuration: .ephemeral)
        for host in hosts {
            guard let url = URL(string: host) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "HEAD"
            request.timeoutInterval = timeout
            group.enter()
            session.dataTask(with: request) { _, response, _ in
                if let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) {
                    lock.lock()
                    success = true
                    lock.unlock()
                }
                group.leave()
            }.resume()
        }
        group.notify(queue: .main) {
            session.finishTasksAndInvalidate()
            completion(success)
        }
    }
}
