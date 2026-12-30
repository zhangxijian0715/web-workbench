import Foundation

/// 方案 B：基于 BSD socket 的本地 HTTP 服务（不依赖 Network 框架）。
final class BSDSocketHTTPServer: HTTPServing {
    let port: UInt16
    let router: Router
    private var descriptor: Int32 = -1
    private let queue = DispatchQueue(label: "local.web-workbench.server.socket", attributes: .concurrent)
    private var source: DispatchSourceRead?
    var onDidStart: (() -> Void)?

    var isRunning: Bool { descriptor >= 0 }

    init(port: UInt16, router: Router) {
        self.port = port
        self.router = router
    }

    func start() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw HTTPServerError.listenFailed("无法创建 socket") }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            close(fd)
            throw HTTPServerError.portInUse(port)
        }
        guard listen(fd, 32) == 0 else {
            close(fd)
            throw HTTPServerError.listenFailed("listen 失败")
        }

        descriptor = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptNext() }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        onDidStart?()
    }

    func stop() {
        source?.cancel()
        source = nil
        descriptor = -1
    }

    private func acceptNext() {
        let fd = accept(descriptor, nil, nil)
        guard fd >= 0 else { return }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        queue.async { [weak self] in self?.serve(handle) }
    }

    private func serve(_ handle: FileHandle) {
        defer { try? handle.close() }
        var buffer = Data()
        let deadline = Date().addingTimeInterval(HTTPLimits.readTimeout)
        while Date() < deadline {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            if HTTPRequestParser.isComplete(buffer) { break }
            if buffer.count > HTTPLimits.maxHeaderBytes + HTTPLimits.maxBodyBytes { break }
        }
        guard let parsed = HTTPRequestParser.parse(buffer) else {
            try? handle.write(contentsOf: HTTPResponse.error(400, "无法解析请求").serialized(headOnly: false))
            return
        }
        let response = router.serve(parsed.request)
        try? handle.write(contentsOf: response.serialized(headOnly: parsed.request.isHead))
    }
}
