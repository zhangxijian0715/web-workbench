import CryptoKit
import Foundation

/// 网站图标解析：根据网站地址找到真实图标并缓存到本地。
/// 顺序：手动指定的图标地址，网页里声明的图标，网站根目录的 favicon.ico。
/// 缓存目录：Application Support/网页工作台/IconCache。
final class SiteIconResolver {
    static let shared = SiteIconResolver()

    struct Icon {
        let data: Data
        let contentType: String
        let source: URL
    }

    private let cacheDirectory: URL
    private let session: URLSession
    private let lock = NSLock()
    private let cacheDays = 7
    private let maxIconBytes = 2 * 1024 * 1024
    private let maxPageBytes = 512 * 1024

    init(cacheDirectory: URL? = nil) {
        let directory = cacheDirectory ?? WorkbenchConfiguration.shared.applicationSupport.appendingPathComponent("IconCache", isDirectory: true)
        self.cacheDirectory = directory
        RuntimePaths.ensureDirectory(directory)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 15
        configuration.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh) WebWorkbench/2.0", "Accept": "image/*,text/html;q=0.8,*/*;q=0.5"]
        session = URLSession(configuration: configuration)
    }

    /// 供主页使用的图标地址。
    static func iconPath(forSite site: String) -> String {
        let encoded = site.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? site
        return "/__api/icon?site=" + encoded
    }

    /// 只允许主页上的网站，避免成为任意地址的代理。
    static func isAllowed(site: String) -> Bool {
        guard let host = URL(string: site)?.host?.lowercased() else { return false }
        return Greeting.websiteShortcuts.contains { URL(string: $0.url)?.host?.lowercased() == host }
    }

    /// 只读缓存，绝不阻塞请求线程。缓存过期后仍可返回旧图，同时触发后台更新。
    func cachedIcon(forSite site: URL) -> Icon? {
        guard let icon = cached(site: site, allowExpired: true) else { return nil }
        if cached(site: site, allowExpired: false) == nil {
            refresh(site: site, hints: [])
        }
        return icon
    }

    /// 自检用：同步执行一次发现流程。
    func fetchProbe(site: URL, hints: [URL]) -> Icon? { fetch(site: site, hints: hints) }

    /// 后台取图标：命中缓存直接返回，否则联网一次并写入缓存。
    func refresh(site: URL, hints: [URL]) {
        DispatchQueue.global(qos: .utility).async { [self] in
            if let icon = fetch(site: site, hints: hints) {
                store(site: site, icon: icon)
            }
        }
    }

    /// 服务启动后在后台预热，主页首次打开时通常已有缓存。
    func prefetch(sites: [Greeting.Shortcut]) {
        for item in sites where item.localIcon == nil {
            guard let site = URL(string: item.url) else { continue }
            DispatchQueue.global(qos: .utility).async { [self] in
                refresh(site: site, hints: item.iconHints.compactMap(URL.init(string:)))
            }
        }
    }

    // MARK: - 发现

    private func fetch(site: URL, hints: [URL]) -> Icon? {
        var candidates: [URL] = []
        candidates.append(contentsOf: hints)
        candidates.append(contentsOf: declaredIcons(pageURL: site))
        candidates.append(site.appendingPathComponent("favicon.ico"))
        var seen = Set<String>()
        for candidate in candidates where seen.insert(candidate.absoluteString).inserted {
            if let icon = download(candidate) { return icon }
        }
        return nil
    }

    /// 读取网页，解析 link rel="icon" 一类声明，优先尺寸大的或 SVG。
    private func declaredIcons(pageURL: URL) -> [URL] {
        guard let page = get(pageURL, maxBytes: maxPageBytes), let html = String(data: page, encoding: .utf8) else { return [] }
        let pattern = #"<link[^>]*rel\s*=\s*["']?[^"'>]*(icon|apple-touch-icon)[^"'>]*["']?[^>]*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        var found: [(url: URL, score: Int)] = []
        for match in regex.matches(in: html, options: [], range: range) {
            guard let range = Range(match.range, in: html) else { continue }
            let tag = String(html[range])
            guard let href = attribute("href", in: tag), let url = URL(string: href, relativeTo: pageURL)?.absoluteURL else { continue }
            guard url.scheme == "http" || url.scheme == "https" else { continue }
            let sizes = attribute("sizes", in: tag) ?? ""
            let largest = sizes.split(separator: "x").compactMap { Int($0) }.max() ?? 0
            var score = largest
            if url.pathExtension.lowercased() == "svg" { score += 1000 }
            if tag.lowercased().contains("apple-touch-icon") { score = max(score, 180) }
            found.append((url, score))
        }
        return found.sorted { $0.score > $1.score }.map { $0.url }
    }

    private func attribute(_ name: String, in tag: String) -> String? {
        let pattern = #"\s"# + name + #"\s*=\s*["']([^"']+)["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(tag.startIndex..., in: tag)
        guard let match = regex.firstMatch(in: tag, options: [], range: range),
              let range = Range(match.range(at: 1), in: tag) else { return nil }
        return String(tag[range]).trimmingCharacters(in: .whitespaces)
    }

    private func download(_ url: URL) -> Icon? {
        guard let data = get(url, maxBytes: maxIconBytes), looksLikeImage(data) else { return nil }
        let type = MimeType.forURL(url) == "application/octet-stream" ? sniff(data) : MimeType.forURL(url)
        return Icon(data: data, contentType: type, source: url)
    }

    private func get(_ url: URL, maxBytes: Int) -> Data? {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Data?
        var request = URLRequest(url: url)
        request.setValue(url.host, forHTTPHeaderField: "Referer")
        let task = session.dataTask(with: request) { data, response, _ in
            defer { semaphore.signal() }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data, data.count <= maxBytes else { return }
            result = data
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + 15)
        return result
    }

    private func sniff(_ data: Data) -> String {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if data.starts(with: [0xFF, 0xD8]) { return "image/jpeg" }
        if data.starts(with: [0x47, 0x49, 0x46]) { return "image/gif" }
        if data.starts(with: [0x00, 0x00, 0x01, 0x00]) { return "image/x-icon" }
        if let text = String(data: data, encoding: .utf8), text.contains("<svg") { return "image/svg+xml" }
        if data.starts(with: [0x52, 0x49, 0x46, 0x46]) { return "image/webp" }
        return "application/octet-stream"
    }

    private func looksLikeImage(_ data: Data) -> Bool {
        sniff(data) != "application/octet-stream"
    }

    // MARK: - 缓存

    private func cacheKey(_ site: URL) -> String {
        let digest = SHA256.hash(data: Data(site.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private struct Meta: Codable {
        let source: String
        let contentType: String
        let fetchedAt: Date
    }

    private func cached(site: URL, allowExpired: Bool) -> Icon? {
        lock.lock()
        defer { lock.unlock() }
        let key = cacheKey(site)
        let metaURL = cacheDirectory.appendingPathComponent(key + ".json")
        let dataURL = cacheDirectory.appendingPathComponent(key + ".bin")
        guard let metaData = try? Data(contentsOf: metaURL),
              let meta = try? JSONDecoder().decode(Meta.self, from: metaData),
              let data = try? Data(contentsOf: dataURL),
              allowExpired || Date().timeIntervalSince(meta.fetchedAt) < TimeInterval(cacheDays) * 86400,
              let source = URL(string: meta.source) else { return nil }
        return Icon(data: data, contentType: meta.contentType, source: source)
    }

    private func store(site: URL, icon: Icon) {
        lock.lock()
        defer { lock.unlock() }
        let key = cacheKey(site)
        let meta = Meta(source: icon.source.absoluteString, contentType: icon.contentType, fetchedAt: Date())
        if let metaData = try? JSONEncoder().encode(meta) {
            try? metaData.write(to: cacheDirectory.appendingPathComponent(key + ".json"), options: .atomic)
            try? icon.data.write(to: cacheDirectory.appendingPathComponent(key + ".bin"), options: .atomic)
        }
    }

    func clearCache() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: cacheDirectory)
        RuntimePaths.ensureDirectory(cacheDirectory)
    }
}
