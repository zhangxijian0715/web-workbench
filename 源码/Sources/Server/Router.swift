import Foundation

/// 路由。支持精确匹配与前缀匹配，按注册顺序处理。
final class Router {
    struct Route {
        let method: String?
        let prefix: String
        let exact: Bool
        let handler: (HTTPRequest, [String: String]) -> HTTPResponse
    }

    private(set) var routes: [Route] = []

    func add(method: String? = nil, prefix: String, exact: Bool = false, handler: @escaping (HTTPRequest, [String: String]) -> HTTPResponse) {
        routes.append(Route(method: method, prefix: prefix, exact: exact, handler: handler))
    }

    func get(_ path: String, exact: Bool = true, handler: @escaping (HTTPRequest) -> HTTPResponse) {
        add(method: "GET", prefix: path, exact: exact) { request, _ in handler(request) }
    }

    func serve(_ request: HTTPRequest) -> HTTPResponse {
        let path = normalize(request.path)
        let result = routes.first { route in
            if let method = route.method {
                let allowed = method.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                let accepted = allowed.contains(request.method) || (request.method == "HEAD" && allowed.contains("GET"))
                if !accepted { return false }
            }
            if route.exact { return path == route.prefix }
            return path == route.prefix || path.hasPrefix(route.prefix.hasSuffix("/") ? route.prefix : route.prefix + "/")
        }
        guard let matched = result else {
            return .error(404, "没有这个地址：\(path)")
        }
        let params = parameters(for: request, route: matched, path: path)
        return applyMiddleware(request, matched.handler(request, params))
    }

    /// 规范化路径：合并重复斜杠，按浏览器规则消解 `.` 与 `..` 段，去掉末尾斜杠。
    private func normalize(_ path: String) -> String {
        let segments = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var stack: [String] = []
        for segment in segments {
            if segment == "." { continue }
            if segment == ".." {
                if !stack.isEmpty { stack.removeLast() }
                continue
            }
            stack.append(segment)
        }
        let joined = stack.joined(separator: "/")
        if joined.isEmpty { return "/" }
        return "/" + joined
    }

    private func parameters(for request: HTTPRequest, route: Route, path: String) -> [String: String] {
        var params = request.query
        let prefix = route.exact ? route.prefix : (route.prefix.hasSuffix("/") ? route.prefix : route.prefix + "/")
        if path.hasPrefix(prefix) && !route.exact {
            params["__rest"] = String(path.dropFirst(prefix.count))
        }
        return params
    }
}

/// 预留的中间件扩展点（日志、鉴权、压缩等可以在此插入）。
extension Router {
    struct Middleware {
        let name: String
        let transform: (HTTPRequest, HTTPResponse) -> HTTPResponse
    }

    private static var middlewares: [Middleware] = []

    func applyMiddleware(_ request: HTTPRequest, _ response: HTTPResponse) -> HTTPResponse {
        Router.middlewares.reduce(response) { current, middleware in
            middleware.transform(request, current)
        }
    }

    static let loggingMiddleware = Middleware(name: "log") { request, response in
        AppLog.info("\(request.method) \(request.rawPath) -> \(response.status)")
        return response
    }
}
