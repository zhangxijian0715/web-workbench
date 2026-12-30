import Foundation

/// 把扫描到的 Three.js 地址下载到镜像目录。
/// 镜像目录结构：ThreeMirror/<host>/<url 路径>，这样离线时只需把域名换成 /__three/。
struct ThreeDownloader {
    let mirrorDirectory: URL
    let session: URLSession
    let maxDepth: Int = 3

    init(mirrorDirectory: URL) {
        self.mirrorDirectory = mirrorDirectory
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: configuration)
    }

    struct Outcome {
        var downloaded: [URL] = []
        var failed: [(url: URL, reason: String)] = []
        var skipped: [URL] = []
    }

    func localURL(for remote: URL) -> URL {
        let host = remote.host ?? "unknown"
        var path = remote.path
        if path.isEmpty || path == "/" { path = "/index.js" }
        return mirrorDirectory.appendingPathComponent(host + path, isDirectory: false)
    }

    func mirrorPath(for remote: URL) -> String {
        let host = remote.host ?? "unknown"
        var path = remote.path
        if path.isEmpty || path == "/" { path = "/index.js" }
        return "/__three/\(host)\(path)"
    }

    func download(_ references: [ThreeReference], completion: @escaping (Outcome) -> Void) {
        var outcome = Outcome()
        let group = DispatchGroup()
        let lock = NSLock()
        var queue = references.compactMap { $0.url }.filter { $0.scheme == "http" || $0.scheme == "https" }
        queue = Array(Set(queue.map { $0.absoluteString })).compactMap { URL(string: $0) }
        var visited: Set<String> = []
        var depth = 0
        var level = queue

        while !level.isEmpty && depth < maxDepth {
            var next: [URL] = []
            for remote in level {
                if visited.contains(remote.absoluteString) { continue }
                visited.insert(remote.absoluteString)
                let destination = localURL(for: remote)
                if FileManager.default.fileExists(atPath: destination.path) {
                    lock.lock()
                    outcome.skipped.append(remote)
                    lock.unlock()
                    if depth < maxDepth, let dependencies = dependencies(in: destination, base: remote) {
                        next.append(contentsOf: dependencies)
                    }
                    continue
                }
                group.enter()
                session.dataTask(with: remote) { data, response, error in
                    defer { group.leave() }
                    if let error {
                        lock.lock()
                        outcome.failed.append((remote, error.localizedDescription))
                        lock.unlock()
                        return
                    }
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        lock.lock()
                        outcome.failed.append((remote, "HTTP \(http.statusCode)"))
                        lock.unlock()
                        return
                    }
                    guard let data, !data.isEmpty else {
                        lock.lock()
                        outcome.failed.append((remote, "空文件"))
                        lock.unlock()
                        return
                    }
                    do {
                        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try data.write(to: destination, options: .atomic)
                        lock.lock()
                        outcome.downloaded.append(destination)
                        lock.unlock()
                        AppLog.info("three mirror saved \(remote.absoluteString)")
                    } catch {
                        lock.lock()
                        outcome.failed.append((remote, error.localizedDescription))
                        lock.unlock()
                    }
                }.resume()
            }
            group.wait(timeout: .now() + 120)
            // 第二轮：抓取刚下载文件里的相对引用
            for remote in level {
                let destination = localURL(for: remote)
                if FileManager.default.fileExists(atPath: destination.path),
                   let dependencies = dependencies(in: destination, base: remote) {
                    next.append(contentsOf: dependencies)
                }
            }
            level = next
            depth += 1
        }
        group.notify(queue: .main) {
            completion(outcome)
        }
    }

    /// 解析 JS 模块里的相对 import，以便把依赖一起镜像。
    func dependencies(in file: URL, base: URL) -> [URL]? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let pattern = #"(?:from|import)\s*\(?\s*["'](\.{1,2}/[^"']+)["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        var results: [URL] = []
        regex.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match, let range = Range(match.range(at: 1), in: text) else { return }
            let specifier = String(text[range])
            if specifier.hasSuffix(".js") == false && specifier.contains(".") == false { return }
            let resolved = URL(string: specifier, relativeTo: base)?.absoluteURL ?? base
            results.append(resolved)
        }
        return results
    }
}

/// 方案 B：用 curl 下载（Network 框架不可用或需要走代理时）。
struct ThreeDownloaderCurl {
    let mirrorDirectory: URL

    func download(_ remote: URL, completion: @escaping (Bool) -> Void) {
        let destination = ThreeDownloader(mirrorDirectory: mirrorDirectory).localURL(for: remote)
        try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = ["--fail", "--location", "--silent", "--show-error", "--max-time", "120", "--output", destination.path, remote.absoluteString]
        process.terminationHandler = { _ in
            completion(FileManager.default.fileExists(atPath: destination.path))
        }
        do {
            try process.run()
        } catch {
            completion(false)
        }
    }
}
