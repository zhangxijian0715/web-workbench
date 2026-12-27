import Foundation

/// 判断一个本地网页能否直接用 file:// 打开，还是必须经过本地 HTTP 服务。
enum HTMLInspector {
    enum Result {
        case safe
        case needsServer([String])
        case unreadable
    }

    private static let maxFileSize = 2_000_000
    private static let maxScannedFiles = 32

    private static let rules: [(reason: String, pattern: String)] = [
        ("ES Module", #"<script\b[^>]*\btype\s*=\s*["']?module\b"#),
        ("ES Module", #"\brel\s*=\s*["'][^"']*modulepreload[^"']*["']"#),
        ("ES Module", #"\bimport\s*\("#),
        ("ES Module", #"\bimport\s+["']"#),
        ("ES Module", #"\b(?:import|export)\b[\s\S]*?\bfrom\s*["']"#),
        ("fetch 请求", #"\bfetch\s*\("#),
        ("XMLHttpRequest", #"\bXMLHttpRequest\b"#),
        ("Web Worker", #"\b(?:new\s+)?(?:Shared)?Worker\s*\("#),
        ("本地存储", #"\b(?:localStorage|sessionStorage|indexedDB|caches|document\.cookie)\b"#),
        ("CORS 相关配置", #"\bcrossorigin\b"#),
        ("CORS 相关配置", #"\bwithCredentials\s*=\s*true\b"#),
        ("CORS 相关配置", #"\bmode\s*:\s*["']cors["']"#),
        ("CORS 相关配置", #"\bcredentials\s*:\s*["']include["']"#),
        ("CORS 相关配置", #"\bAccess-Control-Allow-Origin\b"#),
    ]

    static let extensions: Set<String> = ["html", "htm", "xhtml"]

    static func isHTML(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    /// 从网页出发，顺着它引用的本地脚本一层层检查，最多扫描 32 个文件。
    static func inspect(_ htmlURL: URL) -> Result {
        guard let html = readText(at: htmlURL) else { return .unreadable }

        var found = reasons(in: html)
        var visited: Set<String> = [htmlURL.path]
        var queue = [htmlURL]
        var scanned = 0

        while !queue.isEmpty && scanned < maxScannedFiles {
            let url = queue.removeFirst()
            scanned += 1
            guard let text = readText(at: url) else { continue }

            if url != htmlURL {
                for reason in reasons(in: text) where !found.contains(reason) {
                    found.append(reason)
                }
            }

            let linked: [URL]
            if isHTML(url) {
                linked = scripts(in: text, baseURL: url) + htmlDocuments(in: text, baseURL: url)
            } else {
                linked = modules(in: text, baseURL: url)
            }
            queue.append(contentsOf: linked.filter { visited.insert($0.path).inserted })
        }

        return found.isEmpty ? .safe : .needsServer(found)
    }

    private static func readText(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), data.count <= maxFileSize else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func reasons(in text: String) -> [String] {
        var found: [String] = []
        for rule in rules where !found.contains(rule.reason) {
            if text.range(of: rule.pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                found.append(rule.reason)
            }
        }
        return found
    }

    /// 网页里 <script src="..."> 指向的本地脚本。
    private static func scripts(in html: String, baseURL: URL) -> [URL] {
        matches(in: html, pattern: #"<script\b([^>]*)>"#).compactMap { attributes in
            guard let source = attribute("src", in: attributes) else { return nil }
            return localURL(source, baseURL: baseURL, allowBareRelative: true)
        }
    }

    /// 网页里 iframe、链接等指向的本地 HTML 子页面。
    private static func htmlDocuments(in html: String, baseURL: URL) -> [URL] {
        matches(in: html, pattern: #"<(?:iframe|a|link|area)\b([^>]*)>"#).compactMap { attributes in
            guard let source = attribute("src", in: attributes) ?? attribute("href", in: attributes) else {
                return nil
            }
            return localURL(source, baseURL: baseURL, allowBareRelative: true,
                             extensions: ["html", "htm", "xhtml"])
        }
    }

    /// 脚本里 import 或 export from 引用的本地模块，只认带路径前缀的写法。
    private static func modules(in script: String, baseURL: URL) -> [URL] {
        let patterns = [
            #"\b(?:import|export)\b[\s\S]*?\bfrom\s*["']([^"']+)["']"#,
            #"\bimport\s*\(\s*["']([^"']+)["']"#,
            #"\bimport\s+["']([^"']+)["']"#,
        ]
        return patterns.flatMap { pattern in
            matches(in: script, pattern: pattern).compactMap { specifier in
                localURL(specifier, baseURL: baseURL, allowBareRelative: false)
            }
        }
    }

    private static func matches(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    private static func attribute(_ name: String, in attributes: String) -> String? {
        let pattern = #"\b"# + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: attributes, range: NSRange(attributes.startIndex..., in: attributes)) else {
            return nil
        }
        for group in 1...3 {
            if let range = Range(match.range(at: group), in: attributes) {
                return String(attributes[range])
            }
        }
        return nil
    }

    private static let remotePrefixes = ["http://", "https://", "data:", "blob:", "mailto:", "javascript:"]

    private static func localURL(_ value: String, baseURL: URL, allowBareRelative: Bool,
                                 extensions: Set<String> = ["js", "mjs", "cjs", ""]) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !remotePrefixes.contains(where: { trimmed.lowercased().hasPrefix($0) }) else {
            return nil
        }
        if !allowBareRelative,
           !["./", "../", "/", "file:"].contains(where: trimmed.hasPrefix) {
            return nil
        }

        guard let url = URL(string: trimmed, relativeTo: baseURL)?.standardized.absoluteURL, url.isFileURL else { return nil }
        return extensions.contains(url.pathExtension.lowercased()) ? url : nil
    }
}
