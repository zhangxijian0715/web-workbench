import Foundation

/// 目录条目。
struct FileEntry {
    let name: String
    let isDirectory: Bool
    let size: Int64
    let modified: Date
    let tags: [FinderTag]
    let kind: FileKind
    let url: URL

    var dictionary: [String: Any] {
        [
            "name": name,
            "dir": isDirectory,
            "size": size,
            "mtime": DateFormatter.localized.string(from: modified),
            "mtime_ts": modified.timeIntervalSince1970,
            "kind": kind.rawValue,
            "tags": tags.map { ["name": $0.name, "color": $0.color.rawValue] }
        ]
    }
}

enum SortKey: String {
    case name, tags, mtime, size, kind
}

enum SortDirection: String {
    case asc, desc
}

/// 目录读取与排序。
struct FileStore {
    let home: URL

    /// 标签读取实现可在设置中切换，每次列目录时取当前配置。
    var tagReader: TagReader {
        WorkbenchConfiguration.shared.tagReader.makeReader()
    }

    init(home: URL = WorkbenchConfiguration.shared.homeDirectory) {
        self.home = home
    }

    func list(relativePath: String) throws -> (url: URL, entries: [FileEntry]) {
        guard let directory = PathResolver.resolveHomeRelative(relativePath) else {
            throw FileStoreError.outsideHome
        }
        guard PathResolver.isInsideHome(directory) else { throw FileStoreError.outsideHome }
        guard let real = PathResolver.existingURL(for: directory) else { throw FileStoreError.notFound }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: real.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw FileStoreError.notDirectory
        }
        let urls = PathResolver.directoryEntries(at: real)
        let entries = urls.compactMap { entry -> FileEntry? in
            self.makeEntry(for: entry)
        }
        return (real, entries)
    }

    func makeEntry(for url: URL) -> FileEntry? {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .totalFileAllocatedSizeKey])
        guard let isDirectory = values?.isDirectory else { return nil }
        let size = Int64(values?.fileSize ?? 0)
        let modified = values?.contentModificationDate ?? Date(timeIntervalSince1970: 0)
        let tags = tagReader.tags(for: url)
        let name = url.lastPathComponent
        return FileEntry(name: name,
                         isDirectory: isDirectory,
                         size: size,
                         modified: modified,
                         tags: tags,
                         kind: FileKind.forFileName(name, isDirectory: isDirectory),
                         url: url)
    }

    func sort(_ entries: [FileEntry], by key: SortKey, direction: SortDirection) -> [FileEntry] {
        let ascending = direction == .asc
        let comparator: (FileEntry, FileEntry) -> Bool = { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            var result: ComparisonResult
            switch key {
            case .name:
                result = lhs.name.compare(rhs.name, options: [.numeric, .caseInsensitive])
            case .tags:
                let l = lhs.tags.map { $0.name }.joined(separator: ",")
                let r = rhs.tags.map { $0.name }.joined(separator: ",")
                if l.isEmpty != r.isEmpty { return !l.isEmpty }
                result = l.compare(r, options: [.numeric, .caseInsensitive])
            case .mtime:
                result = lhs.modified.compare(rhs.modified)
            case .size:
                if lhs.size == rhs.size {
                    result = .orderedSame
                } else if lhs.size < rhs.size {
                    result = .orderedAscending
                } else {
                    result = .orderedDescending
                }
            case .kind:
                result = lhs.kind.rawValue.compare(rhs.kind.rawValue)
            }
            switch result {
            case .orderedSame: return lhs.name.compare(rhs.name, options: [.numeric]) == .orderedAscending
            case .orderedAscending: return ascending
            case .orderedDescending: return !ascending
            }
        }
        return entries.sorted(by: comparator)
    }

    func quickAccess() -> [[String: String]] {
        FinderSidebar.standard.map { item in
            ["label": item.title, "path": item.relativePath, "icon": item.iconName]
        }
    }

    /// 给路径输入框用：解析用户输入，返回目录与可选的选中文件。
    func resolveTarget(_ input: String) -> (directory: String, select: String?)? {
        let url = PathResolver.expand(input)
        guard PathResolver.isInsideHome(url) else { return nil }
        guard let real = PathResolver.existingURL(for: url) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: real.path, isDirectory: &isDirectory) else { return nil }
        guard let relative = PathResolver.relativePathFromHome(real) else { return nil }
        if isDirectory.boolValue { return (relative, nil) }
        return ((relative as NSString).deletingLastPathComponent, real.lastPathComponent)
    }
}

enum FileStoreError: LocalizedError {
    case outsideHome
    case notFound
    case notDirectory

    var errorDescription: String? {
        switch self {
        case .outsideHome: return "只能访问主目录内的文件"
        case .notFound: return "路径不存在"
        case .notDirectory: return "这不是文件夹"
        }
    }
}

extension DateFormatter {
    static let localized: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
}
