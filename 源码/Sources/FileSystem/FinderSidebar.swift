import CoreServices
import Foundation

/// 方案 B：通过 Spotlight 元数据读取标签（kMDItemUserTags）。
struct MetadataItemTagReader: TagReader {
    func tags(for url: URL) -> [FinderTag] {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return [] }
        guard let raw = MDItemCopyAttribute(item, "kMDItemUserTags" as CFString) as? [String] else { return [] }
        return raw.map(ExtendedAttributeTagReader.parse)
    }
}

/// Finder 侧边栏里的常用位置。
struct FinderSidebar {
    struct Item {
        let title: String
        let directory: FileManager.SearchPathDirectory?
        let iconName: String
        let relativePath: String
    }

    static let standard: [Item] = {
        let home = NSHomeDirectory()
        func relative(_ url: URL) -> String {
            let path = url.standardizedFileURL.path
            if path == home { return "" }
            guard path.hasPrefix(home + "/") else { return "" }
            return String(path.dropFirst(home.count + 1))
        }
        func item(_ title: String, _ directory: FileManager.SearchPathDirectory, _ icon: String) -> Item? {
            guard let url = FileManager.default.urls(for: directory, in: .userDomainMask).first else { return nil }
            let rel = relative(url)
            guard !rel.isEmpty else { return nil }
            return Item(title: title, directory: directory, iconName: icon, relativePath: rel)
        }
        var items: [Item] = []
        items.append(Item(title: "主目录", directory: nil, iconName: "home", relativePath: ""))
        let candidates: [(String, FileManager.SearchPathDirectory, String)] = [
            ("桌面", .desktopDirectory, "desktop"),
            ("文稿", .documentDirectory, "document"),
            ("下载", .downloadsDirectory, "download"),
            ("图片", .picturesDirectory, "picture")
        ]
        for entry in candidates {
            if let found = item(entry.0, entry.1, entry.2) { items.append(found) }
        }
        return items
    }()

    static func url(for item: Item) -> URL? {
        guard let directory = item.directory else {
            return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        }
        return FileManager.default.urls(for: directory, in: .userDomainMask).first
    }
}
