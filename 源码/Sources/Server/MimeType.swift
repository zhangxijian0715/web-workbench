import Foundation
import UniformTypeIdentifiers

/// 根据扩展名判断 MIME。先查系统类型库，再查自定义表。
enum MimeType {
    static let table: [String: String] = [
        "html": "text/html; charset=utf-8",
        "htm": "text/html; charset=utf-8",
        "xhtml": "application/xhtml+xml; charset=utf-8",
        "css": "text/css; charset=utf-8",
        "js": "application/javascript; charset=utf-8",
        "mjs": "application/javascript; charset=utf-8",
        "json": "application/json; charset=utf-8",
        "jsonl": "application/json; charset=utf-8",
        "map": "application/json; charset=utf-8",
        "webmanifest": "application/manifest+json",
        "txt": "text/plain; charset=utf-8",
        "md": "text/markdown; charset=utf-8",
        "markdown": "text/markdown; charset=utf-8",
        "csv": "text/csv; charset=utf-8",
        "tsv": "text/tab-separated-values; charset=utf-8",
        "xml": "application/xml; charset=utf-8",
        "svg": "image/svg+xml",
        "png": "image/png",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "gif": "image/gif",
        "webp": "image/webp",
        "avif": "image/avif",
        "bmp": "image/bmp",
        "ico": "image/x-icon",
        "icns": "image/x-icns",
        "heic": "image/heic",
        "tiff": "image/tiff",
        "mp4": "video/mp4",
        "m4v": "video/mp4",
        "mov": "video/quicktime",
        "webm": "video/webm",
        "mkv": "video/x-matroska",
        "avi": "video/x-msvideo",
        "mp3": "audio/mpeg",
        "m4a": "audio/mp4",
        "aac": "audio/aac",
        "wav": "audio/wav",
        "flac": "audio/flac",
        "ogg": "audio/ogg",
        "opus": "audio/opus",
        "woff": "font/woff",
        "woff2": "font/woff2",
        "ttf": "font/ttf",
        "otf": "font/otf",
        "pdf": "application/pdf",
        "zip": "application/zip",
        "gz": "application/gzip",
        "tar": "application/x-tar",
        "wasm": "application/wasm",
        "py": "text/x-python; charset=utf-8",
        "sh": "text/x-shellscript; charset=utf-8",
        "swift": "text/x-swift; charset=utf-8",
        "c": "text/x-c; charset=utf-8",
        "cpp": "text/x-c++; charset=utf-8",
        "h": "text/x-c; charset=utf-8",
        "java": "text/x-java; charset=utf-8",
        "go": "text/x-go; charset=utf-8",
        "rs": "text/x-rust; charset=utf-8",
        "rb": "text/x-ruby; charset=utf-8",
        "php": "text/x-php; charset=utf-8",
        "sql": "text/x-sql; charset=utf-8",
        "yml": "text/yaml; charset=utf-8",
        "yaml": "text/yaml; charset=utf-8",
        "toml": "text/toml; charset=utf-8",
        "ini": "text/plain; charset=utf-8",
        "conf": "text/plain; charset=utf-8",
        "log": "text/plain; charset=utf-8",
        "lock": "text/plain; charset=utf-8",
        "env": "text/plain; charset=utf-8",
        "ts": "text/typescript; charset=utf-8",
        "tsx": "text/typescript; charset=utf-8",
        "jsx": "text/javascript; charset=utf-8",
        "vue": "text/javascript; charset=utf-8",
        "scss": "text/x-scss; charset=utf-8",
        "less": "text/x-less; charset=utf-8"
    ]

    static func forExtension(_ ext: String) -> String {
        let lower = ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if let known = table[lower] { return known }
        if let type = UTType(filenameExtension: lower)?.preferredMIMEType { return type }
        return "application/octet-stream"
    }

    static func forURL(_ url: URL) -> String {
        forExtension(url.pathExtension)
    }

    static func isTextual(_ type: String) -> Bool {
        type.hasPrefix("text/") || type.contains("json") || type.contains("javascript") || type.contains("xml")
    }

    static func isHTML(_ type: String) -> Bool {
        type.hasPrefix("text/html") || type.hasPrefix("application/xhtml")
    }
}

/// Range 请求解析与 206 响应。
enum ByteRange {
    struct Range {
        let start: Int
        let end: Int
    }

    static func parse(_ header: String, total: Int) -> Range? {
        guard header.hasPrefix("bytes=") else { return nil }
        let spec = String(header.dropFirst("bytes=".count)).split(separator: ",").first ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count == 2 {
            let startText = parts[0].trimmingCharacters(in: .whitespaces)
            let endText = parts[1].trimmingCharacters(in: .whitespaces)
            if startText.isEmpty, let suffix = Int(endText) {
                let start = max(0, total - suffix)
                return Range(start: start, end: total - 1)
            }
            if let start = Int(startText) {
                var end = Int(endText) ?? total - 1
                end = min(end, total - 1)
                if start <= end, start < total { return Range(start: start, end: end) }
            }
        }
        return nil
    }

    static func slice(_ data: Data, range: Range) -> Data {
        let lower = data.startIndex + range.start
        let upper = data.startIndex + range.end + 1
        guard lower <= upper, upper <= data.endIndex else { return Data() }
        return data[lower..<upper]
    }
}
