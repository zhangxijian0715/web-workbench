import Foundation

/// 路径解析：把用户输入、URL 里的相对路径解析成真实文件，并处理文件名编码。
enum PathResolver {
    static let fileManager = FileManager.default

    /// 展开 ~，去掉相对段，并做 Unicode 归一化。
    static func expand(_ input: String, home: URL = WorkbenchConfiguration.shared.homeDirectory) -> URL {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("~") {
            text.removeFirst()
            text = home.path + text
        }
        if text.isEmpty { return home }
        let url = URL(fileURLWithPath: text, isDirectory: text.hasSuffix("/"), relativeTo: home)
        let standardized = url.standardizedFileURL
        return standardized
    }

    /// URL 里的 ~/a/b 路径：相对主目录。
    static func resolveHomeRelative(_ relative: String) -> URL? {
        let home = WorkbenchConfiguration.shared.homeDirectory
        let parts = relative.split(separator: "/").map(String.init).filter { $0.isNotEmpty && $0 != "." }
        if parts.contains("..") { return nil }
        return parts.reduce(home) { $0.appendingPathComponent($1) }
    }

    static func isInsideHome(_ url: URL) -> Bool {
        let homePath = WorkbenchConfiguration.shared.homeDirectory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path == homePath || path.hasPrefix(homePath + "/")
    }

    static func relativePathFromHome(_ url: URL) -> String? {
        let homePath = WorkbenchConfiguration.shared.homeDirectory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path == homePath || path.hasPrefix(homePath + "/") else { return nil }
        if path == homePath { return "" }
        return String(path.dropFirst(homePath.count + 1))
    }

    /// 由于 macOS 文件名可能是 NFD，而 URL 路径可能是 NFC，这里两种形式都尝试。
    static func existingURL(for url: URL) -> URL? {
        if fileManager.fileExists(atPath: url.path) { return url }
        let variants = [url.path.precomposedStringWithCanonicalMapping,
                       url.path.decomposedStringWithCanonicalMapping,
                       url.path.precomposedStringWithCompatibilityMapping]
        for variant in variants where variant != url.path {
            let candidate = URL(fileURLWithPath: variant)
            if fileManager.fileExists(atPath: candidate.path) { return candidate }
        }
        return matchByName(url)
    }

    /// 在父目录里逐项比较，找到 NFC/NFD 形式不同的同名文件。
    private static func matchByName(_ url: URL) -> URL? {
        let parent = url.deletingLastPathComponent()
        guard let names = try? fileManager.contentsOfDirectory(atPath: parent.path) else { return nil }
        let wanted = url.lastPathComponent.precomposedStringWithCanonicalMapping
        for name in names where name.precomposedStringWithCanonicalMapping == wanted {
            return parent.appendingPathComponent(name)
        }
        return nil
    }

    /// 列举目录。contentsOfDirectory(at:) 遇到非 UTF-8 文件名会抛错，所以同时准备无损版本。
    static func directoryEntries(at url: URL) -> [URL] {
        if let urls = try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            return urls
        }
        return directoryEntriesLossy(at: url)
    }

    /// 用 readdir 读取，任何字节序列都能转成字符串（无效字节替换成 U+FFFD）。
    static func directoryEntriesLossy(at url: URL) -> [URL] {
        var results: [URL] = []
        guard let dir = opendir(url.path) else { return [] }
        defer { closedir(dir) }
        while let entry = readdir(dir) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw -> String in
                let base = raw.baseAddress!.assumingMemoryBound(to: CChar.self)
                let length = strnlen(base, Int(MAXNAMLEN) + 1)
                let bytes = UnsafeBufferPointer(start: base, count: length).map { UInt8(bitPattern: $0) }
                return String(decoding: bytes, as: UTF8.self)
            }
            if name == "." || name == ".." || name.hasPrefix(".") { continue }
            results.append(url.appendingPathComponent(name))
        }
        return results
    }

    /// 读取文本文件内容，自动识别常见编码。
    static func readText(at url: URL, limit: Int = 2 * 1024 * 1024) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: limit)
        return decode(data)
    }

    static func decode(_ data: Data) -> String? {
        if data.count >= 3 && data[data.startIndex] == 0xEF && data[data.startIndex + 1] == 0xBB && data[data.startIndex + 2] == 0xBF {
            return String(data: data.dropFirst(3), encoding: .utf8)
        }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gb18030)) { return gb }
        if let latin = String(data: data, encoding: .isoLatin1) { return latin }
        return nil
    }
}

extension String {
    var isNotEmpty: Bool { !isEmpty }
}
