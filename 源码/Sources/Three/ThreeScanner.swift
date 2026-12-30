import Foundation

/// 一条 Three.js 引用。
struct ThreeReference: Hashable {
    enum Kind: String {
        case scriptTag
        case moduleImport
        case importMap
        case bareSpecifier
        case localFile
    }

    let source: URL
    let url: URL?
    let specifier: String
    let version: String?
    let kind: Kind
    let line: Int
}

/// 扫描 HTML 文件，找出各种形式的 Three.js 引用。
struct ThreeScanner {
    let root: URL
    let skippedDirectories: Set<String> = [
        "Library", "node_modules", ".git", ".Trash", ".cache", ".npm", ".yarn", "Pods", "build", "DerivedData", "ThreeMirror"
    ]
    let maxDepth: Int = 12
    let maxFiles: Int = 20000

    struct Result {
        var references: [ThreeReference] = []
        var scannedFiles = 0
        var skipped = 0
    }

    func scan(progress: ((Int) -> Void)? = nil) -> Result {
        var result = Result()
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        guard let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return result
        }
        var scanned = 0
        for case let url as URL in enumerator {
            if scanned >= maxFiles { break }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let name = url.lastPathComponent
            if values?.isDirectory == true {
                if skippedDirectories.contains(name) || name.hasSuffix(".app") || name.hasSuffix(".bundle") {
                    enumerator.skipDescendants()
                    result.skipped += 1
                }
                continue
            }
            let ext = url.pathExtension.lowercased()
            guard ["html", "htm", "xhtml"].contains(ext) else { continue }
            scanned += 1
            result.scannedFiles += 1
            progress?(scanned)
            result.references.append(contentsOf: Self.scanFile(url))
        }
        return result
    }

    // MARK: - 单文件

    static func scanFile(_ url: URL) -> [ThreeReference] {
        guard let text = PathResolver.readText(at: url) else { return [] }
        return scanText(text, source: url)
    }

    static func scanText(_ text: String, source: URL) -> [ThreeReference] {
        var found: [ThreeReference] = []
        let lines = text.components(separatedBy: "\n")
        let importMap = parseImportMap(text)

        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            // 1. <script src="https://.../three@x.y.z/build/three.min.js">
            if let match = firstMatch(Self.scriptURLPattern, in: trimmed) {
                let value = match[1]
                if value.contains("three") {
                    found.append(ThreeReference(source: source, url: URL(string: value), specifier: value,
                                               version: Self.version(in: value), kind: .scriptTag, line: index + 1))
                }
            }

            // 2. import ... from "https://.../three.module.js"
            for match in allMatches(Self.importURLPattern, in: trimmed) {
                let value = match[1]
                if value.contains("three") {
                    found.append(ThreeReference(source: source, url: URL(string: value), specifier: value,
                                               version: Self.version(in: value), kind: .moduleImport, line: index + 1))
                }
            }

            // 3. import ... from "three" 或 "three/addons/..."
            for match in allMatches(Self.bareImportPattern, in: trimmed) {
                let value = match[1]
                if value == "three" || value.hasPrefix("three/") {
                    let resolved = resolveBare(value, importMap: importMap)
                    found.append(ThreeReference(source: source, url: resolved.url, specifier: value,
                                               version: resolved.version ?? Self.version(in: text), kind: .bareSpecifier, line: index + 1))
                }
            }

            // 4. 本地 three 文件
            if let match = firstMatch(Self.localPattern, in: trimmed) {
                let value = match[1]
                if value.hasPrefix("./") || value.hasPrefix("../") || !value.contains("://") {
                    let local = source.deletingLastPathComponent().appendingPathComponent(value).standardizedFileURL
                    found.append(ThreeReference(source: source, url: local, specifier: value,
                                               version: Self.version(in: line), kind: .localFile, line: index + 1))
                }
            }
        }

        // 5. importmap 本身
        for entry in importMap.entries {
            found.append(ThreeReference(source: source, url: URL(string: entry.target), specifier: entry.prefix,
                                       version: Self.version(in: entry.target), kind: .importMap, line: entry.line))
        }

        var seen: Set<String> = []
        return found.filter { reference in
            let key = reference.specifier + (reference.url?.absoluteString ?? "")
            if seen.contains(key) { return false }
            seen.insert(key)
            return true
        }
    }

    // MARK: - importmap

    struct ImportMapEntry {
        let prefix: String
        let target: String
        let line: Int
    }

    struct ImportMap {
        var entries: [ImportMapEntry] = []
        var isParsed = false

        func resolve(_ specifier: String) -> (url: URL?, version: String?)? {
            if let exact = entries.first(where: { $0.prefix == specifier }) {
                return (URL(string: exact.target), ThreeScanner.version(in: exact.target))
            }
            let prefixEntries = entries.filter { $0.prefix.hasSuffix("/") && specifier.hasPrefix($0.prefix) }
            guard let longest = prefixEntries.max(by: { $0.prefix.count < $1.prefix.count }) else { return nil }
            let target = longest.target + String(specifier.dropFirst(longest.prefix.count))
            return (URL(string: target), ThreeScanner.version(in: longest.target))
        }
    }

    static func parseImportMap(_ text: String) -> ImportMap {
        guard let start = text.range(of: "<script", options: .caseInsensitive) else { return ImportMap() }
        var result = ImportMap()
        var searchRange = start.lowerBound..<text.endIndex
        while let open = text.range(of: "<script", options: .caseInsensitive, range: searchRange),
              let close = text.range(of: ">", range: open.upperBound..<text.endIndex) {
            let tag = String(text[open.lowerBound..<close.lowerBound])
            searchRange = close.upperBound..<text.endIndex
            guard tag.lowercased().contains("importmap") else { continue }
            guard let end = text.range(of: "</script>", options: .caseInsensitive, range: close.upperBound..<text.endIndex) else { break }
            let body = String(text[close.upperBound..<end.lowerBound])
            searchRange = end.upperBound..<text.endIndex
            if let data = body.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let imports = object["imports"] as? [String: String] {
                let line = text[..<close.upperBound].filter { $0 == "\n" }.count + 1
                for (key, value) in imports where key.hasPrefix("three") || value.contains("three") {
                    result.entries.append(ImportMapEntry(prefix: key, target: value, line: line))
                }
                result.isParsed = true
            }
        }
        return result
    }

    static func resolveBare(_ specifier: String, importMap: ImportMap) -> (url: URL?, version: String?) {
        importMap.resolve(specifier) ?? (nil, nil)
    }

    // MARK: - 正则

    static let scriptURLPattern = try! NSRegularExpression(pattern: #"<script[^>]+src\s*=\s*["']([^"']+)["']"#, options: [.caseInsensitive])
    static let importURLPattern = try! NSRegularExpression(pattern: #"(?:from|import)\s*\(?\s*["'](https?://[^"']+)["']"#, options: [])
    static let bareImportPattern = try! NSRegularExpression(pattern: #"(?:from|import)\s*\(?\s*["'](three(?:/[^"']*)?)["']"#, options: [])
    static let localPattern = try! NSRegularExpression(pattern: #"(?:src\s*=|from)\s*["']([^"']*[Tt]hree[^"']*\.js)["']"#, options: [])
    static let versionPattern = try! NSRegularExpression(pattern: #"(?:three@|/three\.r|/r)(\d+(?:\.\d+){0,2})"#, options: [])

    static func version(in text: String) -> String? {
        guard let match = versionPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func allMatches(_ regex: NSRegularExpression, in text: String) -> [[String]] {
        let range = NSRange(text.startIndex..., in: text)
        var results: [[String]] = []
        regex.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match else { return }
            var groups: [String] = []
            for index in 0..<match.numberOfRanges {
                if let range = Range(match.range(at: index), in: text) { groups.append(String(text[range])) }
            }
            if groups.count >= 2 { results.append(groups) }
        }
        return results
    }

    private static func firstMatch(_ regex: NSRegularExpression, in text: String) -> [String]? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        var groups: [String] = []
        for index in 0..<match.numberOfRanges {
            if let range = Range(match.range(at: index), in: text) { groups.append(String(text[range])) }
        }
        return groups
    }
}
