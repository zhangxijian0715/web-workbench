import AppKit
import Foundation

/// 注册所有路由。
enum RouteRegistrar {
    static func registerAll(on router: Router, context: WorkbenchContext) {
        let store = FileStore()
        let staticFiles = StaticRouteHandler()
        let three = ThreeRouteHandler(controller: context.threeMirrorController)
        let raw = RawFileRouteHandler(context: context)
        let api = APIRouteHandler(store: store, context: context)

        // 预检请求
        router.add(method: "OPTIONS", prefix: "/", exact: false) { _, _ in
            var response = HTTPResponse.empty()
            response.headers["Access-Control-Allow-Origin"] = "*"
            response.headers["Access-Control-Allow-Methods"] = "GET, HEAD, OPTIONS"
            response.headers["Access-Control-Allow-Headers"] = "*"
            response.headers["Access-Control-Max-Age"] = "86400"
            return response
        }

        // 主页与文件页
        router.get("/") { _ in
            HomeRouteHandler.page(context: context)
        }
        router.get("/index.html") { _ in HomeRouteHandler.page(context: context) }
        router.get("/files") { request in
            staticFiles.serve("files.html")
        }
        router.add(method: "GET", prefix: "/files", exact: false) { request, params in
            let rest = params["__rest"] ?? ""
            let decoded = rest.removingPercentEncoding ?? rest
            let target = decoded.isEmpty ? "" : decoded
            return .redirect("/files?path=" + (target.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? target))
        }

        // 静态资源
        router.add(method: "GET", prefix: "/__static", exact: false) { _, params in
            staticFiles.serve(params["__rest"] ?? "")
        }
        router.get("/favicon.ico") { _ in .empty(status: 204) }

        // API
        router.get("/__api/status") { _ in api.status() }
        router.get("/__api/online") { _ in api.online() }
        router.get("/__api/poem") { request in api.poem(request: request) }
        router.get("/__api/task") { _ in api.task() }
        router.get("/__api/palette") { _ in api.palette() }
        router.get("/__api/home") { _ in api.homeBundle() }
        router.get("/__api/list") { request in api.list(request) }
        router.get("/__api/resolve") { request in api.resolve(request) }
        router.get("/__api/quick-access") { _ in api.quickAccess() }
        router.get("/__api/log") { _ in api.log() }
        router.get("/__api/inspect") { request in api.inspect(request) }
        router.get("/__api/open") { request in api.open(request) }
        router.get("/__api/reveal") { request in api.reveal(request) }
        router.get("/__api/icon") { request in api.icon(request) }

        // Three.js 镜像
        router.get("/__three/intercept.js") { _ in three.interceptScript() }
        router.get("/__three/sw.js") { _ in three.serviceWorker() }
        router.get("/__three/map") { _ in three.rewriteMap() }
        router.get("/__three/status") { _ in three.status() }
        router.add(method: "GET", prefix: "/__three", exact: false) { _, params in
            three.serveMirror(params["__rest"] ?? "")
        }

        // 主目录文件
        router.add(method: "GET", prefix: "/~", exact: false) { request, params in
            raw.serve(params["__rest"] ?? "", request: request)
        }

        // 其它：404
        router.add(prefix: "/", exact: false) { request, _ in
            .error(404, "没有这个地址：\(request.path)")
        }
    }
}

/// 主页。方案 A：静态页面（前端取 API）；方案 B：服务端渲染。
enum HomeRouteHandler {
    static func page(context: WorkbenchContext) -> HTTPResponse {
        if UserDefaults.standard.string(forKey: "home.render") == "server" {
            return HomePageRenderer(context: context).render()
        }
        return StaticRouteHandler().serve("home.html")
    }
}

/// 静态资源（打包在 Resources/web）。
struct StaticRouteHandler {
    func serve(_ name: String) -> HTTPResponse {
        let clean = name.split(separator: "/").map(String.init).filter { $0 != "." && $0 != ".." }.joined(separator: "/")
        guard !clean.isEmpty else { return .error(404, "缺少文件名") }
        guard let url = RuntimePaths.resourceURL(clean) else {
            return .error(404, "找不到资源 \(clean)")
        }
        guard let data = try? Data(contentsOf: url) else {
            return .error(500, "读取资源失败")
        }
        let type = MimeType.forURL(url)
        return HTTPResponse.data(data, contentType: type).withCachePolicy("no-cache")
    }
}

/// 文件 API。
struct APIRouteHandler {
    let store: FileStore
    let context: WorkbenchContext

    func status() -> HTTPResponse {
        .json(context.statusDictionary()).withHeader("Access-Control-Allow-Origin", "*")
    }

    func online() -> HTTPResponse {
        .json(["online": context.isOnline]).withCachePolicy("no-store")
    }

    func poem(request: HTTPRequest) -> HTTPResponse {
        let date = Date()
        let random = request.query["random"] == "1"
        let poem = random ? PoemLibrary.random() : PoemLibrary.poem(for: date)
        return .json(PoemLibrary.dictionary(for: poem)).withCachePolicy("no-store")
    }

    func task() -> HTTPResponse {
        let today = DailyTasks.taskForToday()
        let tomorrow = DailyTasks.taskForTomorrow()
        var payload: [String: Any] = ["tomorrow": tomorrow.map(DailyTasks.dictionary) ?? NSNull()]
        if let today { payload["today"] = DailyTasks.dictionary(for: today) }
        return .json(payload).withCachePolicy("no-store")
    }

    func palette() -> HTTPResponse {
        let name = UserDefaults.standard.string(forKey: "palette") ?? "hue"
        return .json(DailyPalette.palette(named: name).dictionary).withCachePolicy("no-store")
    }

    func homeBundle() -> HTTPResponse {
        let date = Date()
        let poem = PoemLibrary.poem(for: date)
        let name = UserDefaults.standard.string(forKey: "palette") ?? "hue"
        var payload: [String: Any] = [
            "greeting": Greeting.full(for: date),
            "poem": PoemLibrary.dictionary(for: poem),
            "palette": DailyPalette.palette(named: name).dictionary,
            "online": context.isOnline,
            "shortcuts": Greeting.allShortcuts.map { ["title": $0.title, "url": $0.url, "icon": $0.iconSource, "kind": $0.kind] },
            "date": ISO8601DateFormatter().string(from: date)
        ]
        if let task = DailyTasks.taskForTomorrow() { payload["task"] = DailyTasks.dictionary(for: task) }
        return .json(payload).withCachePolicy("no-store")
    }

    func list(_ request: HTTPRequest) -> HTTPResponse {
        let path = request.query["path"] ?? ""
        do {
            let (url, entries) = try store.list(relativePath: path)
            let sortKey = SortKey(rawValue: request.query["sort"] ?? "") ?? .name
            let direction = SortDirection(rawValue: request.query["dir"] ?? "") ?? .asc
            let sorted = store.sort(entries, by: sortKey, direction: direction)
            return .json([
                "path": PathResolver.relativePathFromHome(url) ?? "",
                "root_name": "~",
                "items": sorted.map { $0.dictionary },
                "quick_access": store.quickAccess(),
                "online": context.isOnline
            ]).withCachePolicy("no-store")
        } catch {
            return .error(400, error.localizedDescription)
        }
    }

    func resolve(_ request: HTTPRequest) -> HTTPResponse {
        guard let input = request.query["path"], !input.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .error(400, "请输入路径")
        }
        guard let target = store.resolveTarget(input) else {
            return .error(404, "路径不存在：\(input)")
        }
        return .json(["directory": target.directory, "select": target.select.map { $0 as Any } ?? NSNull()]).withCachePolicy("no-store")
    }

    func quickAccess() -> HTTPResponse {
        .json(store.quickAccess())
    }

    func log() -> HTTPResponse {
        .json(AppLog.readTail())
    }

    func inspect(_ request: HTTPRequest) -> HTTPResponse {
        guard let relative = request.query["path"], let url = PathResolver.resolveHomeRelative(relative) else {
            return .error(400, "缺少路径")
        }
        let result = HTMLInspector().inspect(url: url)
        return .json([
            "score": result.score,
            "verdict": result.verdict.rawValue,
            "features": result.features.map { ["key": $0.key, "title": $0.title, "weight": $0.weight, "reason": $0.reason, "line": $0.line.map { $0 as Any } ?? NSNull()] }
        ])
    }

    /// 用系统默认方式打开文件（等同 Finder 双击）。
    func open(_ request: HTTPRequest) -> HTTPResponse {
        guard let relative = request.query["path"], let url = PathResolver.resolveHomeRelative(relative) else {
            return .error(400, "缺少路径")
        }
        guard PathResolver.isInsideHome(url) else { return .error(403, "只能打开主目录内的文件") }
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open(url, configuration: configuration) { _, error in
            if let error { AppLog.error("open failed: \(error.localizedDescription)") }
        }
        return .json(["ok": true])
    }

    /// 网站图标：由本地服务代为获取并缓存，主页只用同源地址。
    func icon(_ request: HTTPRequest) -> HTTPResponse {
        guard let site = request.query["site"], !site.isEmpty else { return .error(400, "缺少网站地址") }
        guard SiteIconResolver.isAllowed(site: site), let url = URL(string: site) else { return .error(403, "不支持的网站") }
        if let icon = SiteIconResolver.shared.cachedIcon(forSite: url) {
            return HTTPResponse.data(icon.data, contentType: icon.contentType)
                .withHeader("Cache-Control", "public, max-age=86400")
                .withHeader("X-Icon-Source", icon.source.absoluteString)
                .withCORS()
        }
        if context.isOnline {
            let hints = Greeting.websiteShortcuts.first { $0.url == site }?.iconHints ?? []
            SiteIconResolver.shared.refresh(site: url, hints: hints.compactMap(URL.init(string:)))
        }
        return .error(404, "图标尚未就绪").withCachePolicy("no-store")
    }

    func reveal(_ request: HTTPRequest) -> HTTPResponse {
        guard let relative = request.query["path"], let url = PathResolver.resolveHomeRelative(relative) else {
            return .error(400, "缺少路径")
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return .json(["ok": true])
    }
}

/// 主目录文件直出。
struct RawFileRouteHandler {
    let context: WorkbenchContext

    func serve(_ rest: String, request: HTTPRequest) -> HTTPResponse {
        guard let url = PathResolver.resolveHomeRelative(rest) else { return .error(403, "只能访问主目录内的文件") }
        guard let real = PathResolver.existingURL(for: url) else { return .error(404, "文件不存在") }

        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: real.path, isDirectory: &isDirectory), isDirectory.boolValue {
            let relative = PathResolver.relativePathFromHome(real) ?? ""
            let encoded = relative.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? relative
            return .redirect("/files?path=" + encoded)
        }

        guard let data = try? Data(contentsOf: real) else { return .error(403, "无法读取文件") }
        var type = MimeType.forURL(real)
        var body = data

        if MimeType.isHTML(type), context.configuration.injectThreeIntercept {
            if let text = String(data: data, encoding: .utf8) {
                let mapJSON = threeMapJSON()
                body = Data(HTMLInjector.inject(text, online: context.isOnline, mapJSON: mapJSON).utf8)
            }
        }
        if request.query["download"] == "1" {
            type = "application/octet-stream"
        }
        var response = HTTPResponse.data(body, contentType: type)
        if request.query["download"] == "1" {
            let name = real.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "file"
            response = response.withHeader("Content-Disposition", "attachment; filename=\"\(name)\"; filename*=UTF-8''\(name)")
        }
        response = response.withHeader("Access-Control-Allow-Origin", "*")
        if MimeType.isHTML(type) || MimeType.isTextual(type) {
            response = response.withCachePolicy("no-cache")
        } else {
            response = response.withCachePolicy("max-age=60")
        }

        return rangeResponse(request: request, body: body, type: type, response: response)
    }

    private func threeMapJSON() -> String {
        let table = ThreeOfflineSwitch.shared.rewriteTable()
        guard JSONSerialization.isValidJSONObject(table),
              let data = try? JSONSerialization.data(withJSONObject: table, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return "[]" }
        return json
    }

    private func rangeResponse(request: HTTPRequest, body: Data, type: String, response: HTTPResponse) -> HTTPResponse {
        if let rangeHeader = request.header("range"), let range = ByteRange.parse(rangeHeader, total: body.count) {
            let slice = ByteRange.slice(body, range: range)
            var partial = HTTPResponse.data(slice, contentType: type, status: 206)
            partial = partial.withHeader("Content-Range", "bytes \(range.start)-\(range.end)/\(body.count)")
            partial = partial.withHeader("Accept-Ranges", "bytes")
            return partial
        }
        return response.withHeader("Accept-Ranges", "bytes")
    }
}

/// Three.js 镜像路由。
struct ThreeRouteHandler {
    let controller: ThreeMirrorController

    func interceptScript() -> HTTPResponse {
        let base = RuntimePaths.resourceText("three-intercept.js")
        return .javascript(base).withCachePolicy("no-cache").withCORS()
    }

    func serviceWorker() -> HTTPResponse {
        let base = RuntimePaths.resourceText("three-sw.js")
        let scope = "self.__THREE_ORIGIN = \"http://127.0.0.1:\(WorkbenchConfiguration.shared.port)\";\n"
        return .javascript(scope + base).withHeader("Service-Worker-Allowed", "/").withCachePolicy("no-cache")
    }

    func rewriteMap() -> HTTPResponse {
        .json(["online": ThreeOfflineSwitch.shared.isOnline, "map": ThreeOfflineSwitch.shared.rewriteTable()]).withCachePolicy("no-store")
    }

    func status() -> HTTPResponse {
        .json(controller.statusDictionary())
    }

    func serveMirror(_ rest: String) -> HTTPResponse {
        guard let file = controller.localFile(forMirrorPath: rest) else {
            return .error(404, "镜像里没有这个文件")
        }
        guard let data = try? Data(contentsOf: file) else { return .error(500, "读取镜像失败") }
        return HTTPResponse.data(data, contentType: MimeType.forURL(file))
            .withCORS()
            .withCachePolicy("public, max-age=86400")
    }
}
