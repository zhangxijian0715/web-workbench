import Foundation

/// HTTP 响应。
struct HTTPResponse {
    var status: Int
    var headers: [String: String]
    var body: Data
    var keepAlive: Bool = false

    static func text(_ text: String, status: Int = 200, contentType: String = "text/html; charset=utf-8") -> HTTPResponse {
        HTTPResponse(status: status, headers: ["Content-Type": contentType], body: Data(text.utf8))
    }

    static func html(_ text: String, status: Int = 200) -> HTTPResponse {
        HTTPResponse.text(text, status: status, contentType: "text/html; charset=utf-8")
    }

    static func css(_ text: String) -> HTTPResponse {
        HTTPResponse.text(text, contentType: "text/css; charset=utf-8")
    }

    static func javascript(_ text: String) -> HTTPResponse {
        HTTPResponse.text(text, contentType: "application/javascript; charset=utf-8")
    }

    static func json(_ object: Any, status: Int = 200) -> HTTPResponse {
        let data: Data
        if JSONSerialization.isValidJSONObject(object) || object is [Any] {
            data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
        } else if let string = object as? String {
            data = Data(string.utf8)
        } else {
            data = Data("{}".utf8)
        }
        return HTTPResponse(status: status, headers: ["Content-Type": "application/json; charset=utf-8"], body: data)
    }

    static func data(_ data: Data, contentType: String, status: Int = 200) -> HTTPResponse {
        HTTPResponse(status: status, headers: ["Content-Type": contentType], body: data)
    }

    static func empty(status: Int = 204) -> HTTPResponse {
        HTTPResponse(status: status, headers: [:], body: Data())
    }

    static func redirect(_ location: String, status: Int = 302) -> HTTPResponse {
        HTTPResponse(status: status, headers: ["Location": location], body: Data())
    }

    static func error(_ status: Int, _ message: String) -> HTTPResponse {
        let reason = HTTPStatus.reason(status)
        let escaped = message
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let body = """
        <!DOCTYPE html>
        <html lang="zh-CN"><head><meta charset="utf-8"><title>\(status) \(reason)</title></head>
        <body style="font-family:'霞鹜文楷等宽','LXGW WenKai Mono',sans-serif;padding:48px;color:#444">
        <h1>\(status) \(reason)</h1><p>\(escaped)</p><p><a href="/files">返回文件</a></p>
        </body></html>
        """
        return html(body, status: status)
    }

    static func optionsResponse(allowed: String) -> HTTPResponse {
        var response = empty()
        response.headers["Allow"] = allowed
        return response
    }

    func withHeader(_ key: String, _ value: String) -> HTTPResponse {
        var copy = self
        copy.headers[key] = value
        return copy
    }

    func withCachePolicy(_ value: String) -> HTTPResponse {
        withHeader("Cache-Control", value)
    }

    func withCORS() -> HTTPResponse {
        withHeader("Access-Control-Allow-Origin", "*")
    }

    /// 仅返回头部（HEAD 请求）。
    func headOnly() -> HTTPResponse {
        var copy = self
        copy.body = Data()
        return copy
    }

    func serialized(headOnly: Bool) -> Data {
        var lines: [String] = []
        lines.append("HTTP/1.1 \(status) \(HTTPStatus.reason(status))")
        var all = headers
        if all["Content-Type"] == nil { all["Content-Type"] = "application/octet-stream" }
        if all["Content-Length"] == nil { all["Content-Length"] = String(body.count) }
        all["Connection"] = keepAlive ? "keep-alive" : "close"
        all["Server"] = "WebWorkbench/2.0"
        all["X-Content-Type-Options"] = "nosniff"
        for key in all.keys.sorted() {
            lines.append("\(key): \(all[key]!)")
        }
        lines.append("")
        lines.append("")
        var data = Data(lines.joined(separator: "\r\n").utf8)
        if !headOnly { data.append(body) }
        return data
    }
}

enum HTTPStatus {
    static func reason(_ code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 204: return "No Content"
        case 206: return "Partial Content"
        case 301: return "Moved Permanently"
        case 302: return "Found"
        case 304: return "Not Modified"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 413: return "Payload Too Large"
        case 416: return "Range Not Satisfiable"
        case 500: return "Internal Server Error"
        case 503: return "Service Unavailable"
        default: return "Status"
        }
    }
}
