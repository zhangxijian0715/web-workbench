import Foundation

/// 任何 HTTP 服务实现都要满足这个协议，便于在 Network 框架与 BSD socket 之间切换。
protocol HTTPServing: AnyObject {
    var port: UInt16 { get }
    var router: Router { get }
    var isRunning: Bool { get }
    func start() throws
    func stop()
    var onDidStart: (() -> Void)? { get set }
}

enum HTTPServerError: LocalizedError {
    case portInUse(UInt16)
    case listenFailed(String)

    var errorDescription: String? {
        switch self {
        case .portInUse(let port): return "端口 \(port) 已被占用"
        case .listenFailed(let reason): return "监听失败：\(reason)"
        }
    }
}

/// 读取请求时的缓冲上限。
enum HTTPLimits {
    static let maxHeaderBytes = 64 * 1024
    static let maxBodyBytes = 8 * 1024 * 1024
    static let readTimeout: TimeInterval = 30
}

/// 从原始字节里分离出请求头与请求体。
enum HTTPRequestParser {
    struct Result {
        let request: HTTPRequest
        let remainder: Data
    }

    /// 如果头还没读完，返回 nil。
    static func parse(_ buffer: Data) -> Result? {
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = buffer[buffer.startIndex..<headerEnd.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        var lines = headerText.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst()
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let totalBodyStart = headerEnd.upperBound
        let available = buffer.count - (totalBodyStart - buffer.startIndex)
        let bodyLength = min(contentLength, available)
        let body = buffer[totalBodyStart..<(totalBodyStart + bodyLength)]
        let remainderStart = totalBodyStart + bodyLength
        let remainder = buffer[remainderStart...]
        let request = HTTPRequest.parse(method: String(parts[0]), target: String(parts[1]), headers: headers, body: Data(body))
        return Result(request: request, remainder: Data(remainder))
    }

    /// 是否已经完整读到请求（包含请求体）。
    static func isComplete(_ buffer: Data) -> Bool {
        guard let parsed = parse(buffer) else { return false }
        let contentLength = Int(parsed.request.headers["content-length"] ?? "0") ?? 0
        return parsed.request.body.count >= contentLength
    }
}
