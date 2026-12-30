import Foundation

/// 自检模式：--selftest
/// 不显示菜单栏、不扫描主目录、不占用 8765 端口。
/// 用临时目录和 18765 端口跑一遍核心逻辑与 HTTP 接口。
enum SelfTest {
    struct Failure {
        let name: String
        let detail: String
    }

    private static var failures: [Failure] = []
    private static var passed = 0

    static func runAll() -> Int32 {
        failures = []
        passed = 0
        let fixture = SelfTestFixture()

        unitTests(fixture: fixture)
        liveServerTests(fixture: fixture, engine: .networkFramework, port: 18765)
        liveServerTests(fixture: fixture, engine: .bsdSocket, port: 18766)

        print("")
        print("通过 \(passed) 项，失败 \(failures.count) 项")
        for failure in failures {
            print("FAIL \(failure.name): \(failure.detail)")
        }
        return failures.isEmpty ? 0 : 1
    }

    private static func check(_ name: String, _ condition: @autoclosure () -> Bool, _ detail: @autoclosure () -> String = "") {
        if condition() {
            passed += 1
            print("ok   \(name)")
        } else {
            failures.append(Failure(name: name, detail: detail()))
            print("FAIL \(name) \(detail())")
        }
    }

    // MARK: - 单元测试

    private static func unitTests(fixture: SelfTestFixture) {
        check("decoder utf8", URLPercentDecoder.decode("%E4%B8%AD%E6%96%87.html") == "中文.html")
        check("decoder gb18030", URLPercentDecoder.decode("%D6%D0%CE%C4.html") == "中文.html")
        check("decoder plus literal", URLPercentDecoder.decode("a+b.txt") == "a+b.txt")
        check("decoder plus space", URLPercentDecoder.decode("a+b", plusAsSpace: true) == "a b")

        let parsed = HTTPRequestParser.parse(Data("GET /__api/list?path=a%20b&sort=name HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8))!.request
        check("parser path", parsed.path == "/__api/list", parsed.path)
        check("parser query", parsed.query["path"] == "a b" && parsed.query["sort"] == "name")

        let bodyRequest = "POST /x HTTP/1.1\r\nContent-Length: 5\r\n\r\nhello".data(using: .utf8)!
        let bodyParsed = HTTPRequestParser.parse(bodyRequest)
        check("parser body", bodyParsed?.request.body == Data("hello".utf8) && bodyParsed?.remainder.isEmpty == true)

        let total = 1000
        check("range full", ByteRange.parse("bytes=0-", total: total).map { $0.start == 0 && $0.end == 999 } == true)
        check("range middle", ByteRange.parse("bytes=10-19", total: total).map { $0.start == 10 && $0.end == 19 } == true)
        check("range suffix", ByteRange.parse("bytes=-100", total: total).map { $0.start == 900 && $0.end == 999 } == true)
        check("range invalid", ByteRange.parse("bytes=2000-", total: total) == nil)

        check("mime html", MimeType.forExtension("html").hasPrefix("text/html"))
        check("mime js", MimeType.forExtension("mjs").contains("javascript"))
        check("mime unknown", MimeType.forExtension("zzzz") == "application/octet-stream")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 27
        let sunday = calendar.date(from: components)!
        check("task tomorrow", DailyTasks.taskForTomorrow(of: sunday, calendar: calendar)?.title.contains("红领巾") == true)
        let monday = calendar.date(byAdding: .day, value: 1, to: sunday)!
        check("task none", DailyTasks.taskForTomorrow(of: monday, calendar: calendar) == nil)

        check("poem count", PoemLibrary.all.count >= 20, "\(PoemLibrary.all.count)")
        check("poem lines", PoemLibrary.all.allSatisfy { !$0.lines.isEmpty })
        check("poem stable", PoemLibrary.poem(for: sunday).title == PoemLibrary.poem(for: sunday).title)

        let palettes = (0..<7).compactMap { day -> String? in
            calendar.date(byAdding: .day, value: day, to: sunday).map { DailyPalette.weekdayPalette(for: $0).background }
        }
        check("palette distinct", Set(palettes).count == 7, "\(Set(palettes).count)")

        let moduleHTML = "<html><head><script type=\"module\">import * as THREE from 'three'; localStorage.x = 1;</script></head></html>"
        let moduleResult = HTMLInspector().inspect(text: moduleHTML)
        check("inspector module", moduleResult.needsServer, "score \(moduleResult.score)")
        let plainHTML = "<html><body><h1>你好</h1><img src=\"a.png\"></body></html>"
        check("inspector plain", HTMLInspector().inspect(text: plainHTML).needsServer == false)
        let storageOnly = "<script>localStorage.a = 1</script>"
        check("inspector storage ok", HTMLInspector().inspect(text: storageOnly).needsServer == false)

        let injected = HTMLInjector.inject(plainHTML, online: false, mapJSON: "[{\"remote\":\"https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js\",\"local\":\"/__three/cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js\"}]")
        check("inject marker", injected.contains(HTMLInjector.marker))
        check("inject map", injected.contains("__THREE_MAP"))
        check("inject head", injected.range(of: HTMLInjector.marker)!.lowerBound < injected.range(of: "<body")!.lowerBound)
        check("inject none online", HTMLInjector.inject(plainHTML, online: true, mapJSON: "[]") == plainHTML)
        check("inject idempotent", HTMLInjector.inject(injected, online: false, mapJSON: "[]") == injected)

        let sample = """
        <script type="importmap">{"imports":{"three":"https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js","three/addons/":"https://cdn.jsdelivr.net/npm/three@0.160.0/examples/jsm/"}}</script>
        <script type="module">import * as THREE from 'three'; import { OrbitControls } from 'three/addons/controls/OrbitControls.js';</script>
        <script src="https://unpkg.com/three@0.149.0/build/three.min.js"></script>
        <script src="./lib/three.min.js"></script>
        """
        let references = ThreeScanner.scanText(sample, source: URL(fileURLWithPath: "/tmp/x.html"))
        check("scanner importmap", references.contains { $0.kind == .importMap && $0.specifier == "three/addons/" })
        check("scanner bare resolved", references.contains { $0.kind == .bareSpecifier && $0.url?.absoluteString.contains("OrbitControls") == true })
        check("scanner script tag", references.contains { $0.kind == .scriptTag && $0.version == "0.149.0" })
        check("scanner local", references.contains { $0.kind == .localFile })
        check("scanner version", ThreeScanner.version(in: "https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js") == "0.160.0")

        let home = WorkbenchConfiguration.shared.homeDirectory
        check("path inside", PathResolver.isInsideHome(home.appendingPathComponent("Documents")))
        check("path relative", PathResolver.relativePathFromHome(home.appendingPathComponent("a/b.txt")) == "a/b.txt")
        check("path reject traversal", PathResolver.resolveHomeRelative("../etc/passwd") == nil)

        do {
            let (url, entries) = try FileStore().list(relativePath: fixture.relativePath)
            check("store fixture", url.lastPathComponent == "selftest", url.path)
            check("store entries", entries.contains { $0.name == "index.html" } && entries.contains { $0.name == "中文 名.txt" })
            let files = entries.filter { $0.isDirectory == false }
            let bySize = FileStore().sort(files, by: .size, direction: .desc)
            check("store sort size", bySize.first!.size >= bySize.last!.size, "\(bySize.map { "\($0.name):\($0.size)" })")
            let byDate = FileStore().sort(files, by: .mtime, direction: .asc)
            check("store sort date", byDate.first!.modified <= byDate.last!.modified)
            let byName = FileStore().sort(files, by: .name, direction: .asc)
            check("store sort name", byName.map { $0.name } == byName.map { $0.name }.sorted { $0.compare($1, options: [.numeric, .caseInsensitive]) == .orderedAscending })
            let allByName = FileStore().sort(entries, by: .name, direction: .asc)
            let firstFileIndex = allByName.firstIndex { $0.isDirectory == false } ?? allByName.count
            check("store dirs first", allByName[..<firstFileIndex].allSatisfy { $0.isDirectory })
        } catch {
            check("store fixture", false, error.localizedDescription)
        }
        check("quick access", FileStore().quickAccess().contains { $0["label"] == "主目录" })

        var hour = DateComponents()
        hour.hour = 6
        let morning = calendar.date(from: hour)!
        check("greeting morning", Greeting.word(for: morning).hasPrefix("早上"))
        hour.hour = 12
        check("greeting noon", Greeting.word(for: calendar.date(from: hour)!).hasPrefix("中午"))
        hour.hour = 23
        check("greeting night", Greeting.word(for: calendar.date(from: hour)!).hasPrefix("晚上"))
        check("greeting full", Greeting.full(for: morning) == "早上好！Hahah")

        let serialized = HTTPResponse.text("hello").serialized(headOnly: false)
        let headText = String(data: serialized.prefix(serialized.range(of: Data("\r\n\r\n".utf8))!.lowerBound), encoding: .utf8)!
        check("response head", headText.hasPrefix("HTTP/1.1 200 OK") && headText.contains("Content-Length: 5") && headText.contains("Connection: close"))
        check("response head only", HTTPResponse.text("hello").serialized(headOnly: true).count < serialized.count)

        check("kind folder", FileKind.forFileName("x", isDirectory: true) == .folder)
        check("kind html", FileKind.forFileName("a.HTML", isDirectory: false) == .html)
        check("kind code", FileKind.forFileName("a.mjs", isDirectory: false) == .code)
        check("kind binary", FileKind.forFileName("a.unknownext", isDirectory: false) == .binary)

        check("sidebar home", FinderSidebar.standard.first?.title == "主目录")
        check("sidebar urls", FinderSidebar.standard.allSatisfy { FinderSidebar.url(for: $0) != nil })

        let manifest = ThreeManifest(entries: [:], lastScan: nil, scannedFiles: 0, scannedSources: [])
        let controller = ThreeMirrorController(mirrorDirectory: fixture.directory.appendingPathComponent("mirror", isDirectory: true))
        _ = manifest
        check("mirror empty", controller.manifest.entries.isEmpty && controller.statusText.contains("0"))
        check("mirror traversal nil", controller.localFile(forMirrorPath: "../../etc/passwd") == nil)
        check("mirror missing nil", controller.localFile(forMirrorPath: "cdn.jsdelivr.net/npm/three.module.js") == nil)
    }

    // MARK: - 在线接口测试

    private static func liveServerTests(fixture: SelfTestFixture, engine: WorkbenchConfiguration.ServerEngine, port: UInt16) {
        let label = engine == .networkFramework ? "nw" : "bsd"
        func named(_ name: String) -> String { "\(label) \(name)" }
        let context = WorkbenchContext.shared
        let server: HTTPServing = engine == .networkFramework
            ? NWHTTPServer(port: port, router: context.router)
            : BSDSocketHTTPServer(port: port, router: context.router)
        do {
            try server.start()
        } catch {
            check(named("server start"), false, error.localizedDescription)
            return
        }
        var ready = false
        for _ in 0..<50 {
            if request(port, "HEAD", "/__api/status")?.status == 200 { ready = true; break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        check(named("server ready"), ready)
        guard ready else { server.stop(); return }
        defer { server.stop() }

        let home = request(port, "GET", "/")
        check(named("http home"), home?.status == 200 && home?.body.contains("greeting") == true)

        let files = request(port, "GET", "/files")
        check(named("http files"), files?.status == 200 && files?.body.contains("pathForm") == true)

        let css = request(port, "GET", "/__static/shared.css")
        check(named("http css"), css?.status == 200 && css?.headers["content-type"]?.contains("text/css") == true)

        let traversal = request(port, "GET", "/__static/../Info.plist")
        check(named("http static traversal"), traversal?.status == 404, "\(traversal?.status ?? 0)")

        let listPath = "/__api/list?path=" + (fixture.relativePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")
        let list = request(port, "GET", listPath)
        let listJSON = list?.json()
        let items = listJSON?["items"] as? [[String: Any]] ?? []
        check(named("http list"), list?.status == 200 && items.contains { ($0["name"] as? String) == "index.html" })
        check(named("http list tags"), items.allSatisfy { ($0["tags"] as? [[String: Any]]) != nil })
        check(named("http list quick"), (listJSON?["quick_access"] as? [[String: String]])?.isEmpty == false)

        let resolve = request(port, "GET", "/__api/resolve?path=" + (fixture.relativePath + "/index.html").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)
        let resolveJSON = resolve?.json()
        check(named("http resolve file"), resolve?.status == 200 && resolveJSON?["select"] as? String == "index.html")

        let missing = request(port, "GET", "/__api/resolve?path=" + "no/such/path".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)
        check(named("http resolve missing"), missing?.status == 404)

        let encodedPath = fixture.relativePath.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        let document = request(port, "GET", "/~/" + encodedPath + "/index.html")
        check(named("http document"), document?.status == 200 && document?.headers["content-type"]?.contains("text/html") == true)
        check(named("http cors"), document?.headers["access-control-allow-origin"] == "*")

        let chinese = "中文 名.txt".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
        let chineseFile = request(port, "GET", "/~/" + encodedPath + "/" + chinese)
        check(named("http chinese name"), chineseFile?.status == 200)

        let gbBytes = "中文 名.txt".data(using: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))))!
        let gbEncoded = gbBytes.map { String(format: "%%%02X", $0) }.joined()
        let gbFile = request(port, "GET", "/~/" + encodedPath + "/" + gbEncoded)
        check(named("http gb18030 name"), gbFile?.status == 200, "\(gbFile?.status ?? 0)")

        let nfdName = "e\u{301}.txt".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
        let nfdFile = request(port, "GET", "/~/" + encodedPath + "/" + nfdName)
        check(named("http nfc nfd"), nfdFile?.status == 200, "\(nfdFile?.status ?? 0)")

        let range = request(port, "GET", "/~/" + encodedPath + "/range.txt", headers: ["Range": "bytes=2-5"])
        check(named("http range"), range?.status == 206 && range?.body == "2345", "\(range?.status ?? 0)")

        let outside = request(port, "GET", "/~/../etc/passwd")
        check(named("http outside"), outside?.status == 404 || outside?.status == 403, "\(outside?.status ?? 0)")

        let notFound = request(port, "GET", "/no/such")
        check(named("http 404"), notFound?.status == 404)

        let options = request(port, "OPTIONS", "/__api/list")
        check(named("http options"), options?.status == 204 && options?.headers["access-control-allow-origin"] == "*")

        let head = request(port, "HEAD", "/~/" + encodedPath + "/range.txt")
        check(named("http head"), head?.status == 200 && head?.body.isEmpty == true)

        let directory = request(port, "GET", "/~/" + encodedPath + "/sub")
        check(named("http directory redirect"), directory?.status == 302 && directory?.headers["location"]?.hasPrefix("/files?path=") == true)

        let poem = request(port, "GET", "/__api/poem")?.json()
        check(named("http poem"), (poem?["lines"] as? [String])?.isEmpty == false)
        let task = request(port, "GET", "/__api/task")?.json()
        check(named("http task"), task?["tomorrow"] != nil || task?["tomorrow"] is NSNull)
        let bundle = request(port, "GET", "/__api/home")?.json()
        check(named("http home bundle"), bundle?["greeting"] as? String != nil && (bundle?["shortcuts"] as? [[String: String]])?.isEmpty == false)
        let iconMissing = request(port, "GET", "/__api/icon")
        check(named("http icon needs site"), iconMissing?.status == 400)
        let iconForeign = request(port, "GET", "/__api/icon?site=https%3A%2F%2Fexample.com")
        check(named("http icon rejects foreign"), iconForeign?.status == 403)
        let iconGitHub = request(port, "GET", "/__api/icon?site=https%3A%2F%2Fgithub.com")
        check(named("http icon github"), iconGitHub?.status == 200 || iconGitHub?.status == 404, "\(iconGitHub?.status ?? -1)")
        let sw = request(port, "GET", "/__three/sw.js")
        check(named("http sw"), sw?.status == 200 && sw?.headers["service-worker-allowed"] == "/")
        let intercept = request(port, "GET", "/__three/intercept.js")
        check(named("http intercept"), intercept?.status == 200 && intercept?.body.contains("__THREE_MAP") == true)
        let mirrorMissing = request(port, "GET", "/__three/cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js")
        check(named("http mirror missing"), mirrorMissing?.status == 404)
        let mirrorTraversal = request(port, "GET", "/__three/..%2F..%2Fmanifest.json")
        check(named("http mirror traversal"), mirrorTraversal?.status == 404)

        let inspect = request(port, "GET", "/__api/inspect?path=" + (fixture.relativePath + "/index.html").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)?.json()
        check(named("http inspect"), (inspect?["verdict"] as? String) == "firefoxFine", "\(inspect ?? [:])")
        let logReply = request(port, "GET", "/__api/log")
        check(named("http log"), (logReply?.jsonArray() as? [String])?.isEmpty == false, "\(logReply?.status ?? 0) count=\(logReply?.data.count ?? 0)")
        check(named("http online"), request(port, "GET", "/__api/online")?.json()?["online"] != nil)

        let post = request(port, "POST", "/__api/list")
        check(named("http post rejected"), post?.status == 404 || post?.status == 405)

        // 断网注入
        ThreeOfflineSwitch.shared.setOnline(false)
        let injectedDocument = request(port, "GET", "/~/" + encodedPath + "/index.html")
        ThreeOfflineSwitch.shared.setOnline(true)
        check(named("http offline inject"), injectedDocument?.body.contains(HTMLInjector.marker) == true)

        // 连续两次请求（服务稳定性）
        let again = request(port, "GET", "/__api/status")
        check(named("http repeat"), again?.status == 200)

        // 大一点的文件
        let bigPath = fixture.directory.appendingPathComponent("big.bin")
        if FileManager.default.fileExists(atPath: bigPath.path) == false {
            var data = Data(count: 300 * 1024)
            for index in stride(from: 0, to: data.count, by: 4096) { data[index] = UInt8(index % 251) }
            try? data.write(to: bigPath)
        }
        let big = request(port, "GET", "/~/" + encodedPath + "/big.bin")
        check(named("http big file"), big?.data.count == 300 * 1024, "\(big?.data.count ?? 0)")
        let bigRange = request(port, "GET", "/~/" + encodedPath + "/big.bin", headers: ["Range": "bytes=1023-2047"])
        check(named("http big range"), bigRange?.status == 206 && bigRange?.data.count == 1025, "\(bigRange?.status ?? 0) \(bigRange?.data.count ?? 0)")
    }

    // MARK: - 请求工具

    struct Reply {
        let status: Int
        let headers: [String: String]
        let body: String
        let data: Data

        func json() -> [String: Any]? {
            try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }

        func jsonArray() -> [Any]? {
            try? JSONSerialization.jsonObject(with: data) as? [Any]
        }
    }

    private static func request(_ port: UInt16, _ method: String, _ path: String, headers: [String: String] = [:]) -> Reply? {
        guard let url = URL(string: "http://127.0.0.1:\(port)" + path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 5
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let semaphore = DispatchSemaphore(value: 0)
        var reply: Reply?
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirectDelegate(), delegateQueue: nil)
        session.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse, let data {
                var fields: [String: String] = [:]
                for (key, value) in http.allHeaderFields {
                    fields[String(describing: key).lowercased()] = String(describing: value)
                }
                reply = Reply(status: http.statusCode, headers: fields, body: String(decoding: data, as: UTF8.self), data: data)
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 6)
        session.finishTasksAndInvalidate()
        return reply
    }
}

/// 测试时不跟随重定向，便于断言 302。
final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// 测试夹具：在数据目录里建一个 selftest 文件夹（位于主目录内，可被服务访问）。
struct SelfTestFixture {
    let directory: URL
    let relativePath: String

    init() {
        let base = WorkbenchConfiguration.shared.applicationSupport.appendingPathComponent("selftest", isDirectory: true)
        directory = base
        relativePath = PathResolver.relativePathFromHome(base) ?? ""
        let fm = FileManager.default
        try? fm.removeItem(at: base)
        try? fm.createDirectory(at: base.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try? "<html><head><title>t</title></head><body><h1>测试</h1></body></html>".write(to: base.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try? "<html><body>plain</body></html>".write(to: base.appendingPathComponent("plain.html"), atomically: true, encoding: .utf8)
        try? "0123456789".write(to: base.appendingPathComponent("range.txt"), atomically: true, encoding: .utf8)
        try? "你好".write(to: base.appendingPathComponent("中文 名.txt"), atomically: true, encoding: .utf8)
        try? "e".precomposedStringWithCanonicalMapping.write(to: base.appendingPathComponent("e\u{301}.txt"), atomically: true, encoding: .utf8)
        try? "{\"a\":1}".write(to: base.appendingPathComponent("sub/data.json"), atomically: true, encoding: .utf8)
    }
}
