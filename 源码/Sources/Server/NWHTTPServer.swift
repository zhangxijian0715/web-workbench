import Foundation
import Network

/// 方案 A：基于 Network 框架（NWListener）的本地 HTTP 服务。
final class NWHTTPServer: HTTPServing {
    let port: UInt16
    let router: Router
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "local.web-workbench.server.nw")
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private let lock = NSLock()
    var onDidStart: (() -> Void)?

    var isRunning: Bool { listener != nil }

    init(port: UInt16, router: Router) {
        self.port = port
        self.router = router
    }

    func start() throws {
        let parameters: NWParameters
        parameters = .tcp
        parameters.allowLocalEndpointReuse = true
        let nwPort = NWEndpoint.Port(rawValue: port) ?? 8765
        let listener = try NWListener(using: parameters, on: nwPort)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                AppLog.info("NWListener ready on \(self?.port ?? 0)")
                self?.onDidStart?()
            case .failed(let error):
                AppLog.error("NWListener failed: \(error)")
            default:
                break
            }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
        lock.lock()
        let all = connections.values
        connections.removeAll()
        lock.unlock()
        all.forEach { $0.cancel() }
    }

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        lock.lock()
        connections[id] = connection
        lock.unlock()
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            if case .failed = state {
                if let connection { self?.remove(connection) }
            }
            if case .cancelled = state {
                if let connection { self?.remove(connection) }
            }
        }
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func remove(_ connection: NWConnection) {
        lock.lock()
        connections.removeValue(forKey: ObjectIdentifier(connection))
        lock.unlock()
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var accumulated = buffer
            if let data { accumulated.append(data) }
            if accumulated.count > HTTPLimits.maxHeaderBytes + HTTPLimits.maxBodyBytes {
                self.respond(connection, request: nil, response: .error(413, "请求过大"))
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            if HTTPRequestParser.isComplete(accumulated) || (isComplete && !accumulated.isEmpty) {
                if let parsed = HTTPRequestParser.parse(accumulated) {
                    self.dispatch(parsed.request, connection: connection, remainder: parsed.remainder)
                } else {
                    self.respond(connection, request: nil, response: .error(400, "无法解析请求"))
                    connection.cancel()
                }
                return
            }
            if isComplete {
                connection.cancel()
                return
            }
            self.receive(connection, buffer: accumulated)
        }
    }

    private func dispatch(_ request: HTTPRequest, connection: NWConnection, remainder: Data) {
        let response = router.serve(request)
        respond(connection, request: request, response: response)
        let keepAlive = response.keepAlive
            && request.header("connection")?.lowercased() != "close"
            && remainder.isEmpty
        if keepAlive {
            receive(connection, buffer: Data())
        }
    }

    private func respond(_ connection: NWConnection, request: HTTPRequest?, response: HTTPResponse) {
        let headOnly = request?.isHead ?? false
        let payload = response.serialized(headOnly: headOnly)
        connection.send(content: payload, completion: .contentProcessed { [weak connection] _ in
            // 等数据真正发出后再关闭连接，避免响应被取消。
            if response.keepAlive == false { connection?.cancel() }
        })
    }
}
