import Foundation

/// 文件类别。前端根据类别选择图标。
enum FileKind: String {
    case folder, html, code, style, json, markdown, text, image, video, audio, archive, pdf, sheet, slide, font, config, binary

    static let groups: [FileKind: Set<String>] = [
        .html: ["html", "htm", "xhtml", "mht", "mhtml"],
        .code: ["js", "mjs", "cjs", "ts", "tsx", "jsx", "vue", "py", "sh", "zsh", "bash", "swift", "c", "cpp", "cc", "h", "hpp", "java", "go", "rs", "rb", "php", "sql", "m"],
        .style: ["css", "scss", "less", "sass", "styl"],
        .json: ["json", "jsonl", "map", "webmanifest", "geojson"],
        .markdown: ["md", "markdown", "mdown"],
        .text: ["txt", "log", "rtf"],
        .image: ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "ico", "heic", "tiff", "avif"],
        .video: ["mp4", "mov", "avi", "mkv", "webm", "m4v", "wmv", "flv"],
        .audio: ["mp3", "wav", "flac", "aac", "ogg", "m4a", "wma", "ape", "opus"],
        .archive: ["zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz", "dmg", "pkg"],
        .pdf: ["pdf"],
        .sheet: ["xls", "xlsx", "numbers", "csv", "tsv"],
        .slide: ["ppt", "pptx", "key"],
        .font: ["ttf", "otf", "woff", "woff2", "eot"],
        .config: ["yml", "yaml", "toml", "ini", "conf", "cfg", "env", "lock", "plist"]
    ]

    static func forFileName(_ name: String, isDirectory: Bool) -> FileKind {
        if isDirectory { return .folder }
        let ext = (name as NSString).pathExtension.lowercased()
        if ext.isEmpty { return .binary }
        for (kind, extensions) in groups where extensions.contains(ext) {
            return kind
        }
        return .binary
    }

    static func isWebPage(_ name: String) -> Bool {
        forFileName(name, isDirectory: false) == .html
    }

    /// 默认排序权重：文件夹始终在前，其它按类别。
    var rank: Int {
        switch self {
        case .folder: return 0
        case .html: return 1
        case .markdown: return 2
        case .code, .style, .json, .config: return 3
        case .text: return 4
        case .image: return 5
        case .video: return 6
        case .audio: return 7
        case .sheet, .slide, .pdf: return 8
        case .archive, .font: return 9
        case .binary: return 10
        }
    }
}
