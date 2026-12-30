import Foundation

/// 探测本地服务是否已在运行（可能由另一个实例启动）。
enum WorkbenchProbe {
    static func isServerRunning(port: UInt16 = WorkbenchConfiguration.shared.port, timeout: Double = 1.2) -> Bool {
        let urlString = "http://127.0.0.1:\(port)/__api/status"
        guard let url = URL(string: urlString) else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = timeout

        var semaphore: DispatchSemaphore? = DispatchSemaphore(value: 0)
        var ok = false
        let session = URLSession(configuration: .ephemeral)
        session.dataTask(with: request) { _, response, _ in
            if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                ok = true
            }
            semaphore?.signal()
        }.resume()
        _ = semaphore?.wait(timeout: .now() + timeout)
        semaphore = nil
        session.finishTasksAndInvalidate()
        return ok
    }

    /// 备选：直接探测端口是否有人监听。
    static func isPortOpen(port: UInt16) -> Bool {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(descriptor, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }
}
