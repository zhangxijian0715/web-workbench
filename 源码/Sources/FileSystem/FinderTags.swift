import Foundation

/// Finder 标签颜色编号（与 Finder 一致）。
enum FinderTagColor: Int {
    case none = 0
    case gray = 1
    case green = 2
    case purple = 3
    case blue = 4
    case yellow = 5
    case red = 6
    case orange = 7

    var hex: String {
        switch self {
        case .none: return "#8e8e93"
        case .gray: return "#8e8e93"
        case .green: return "#34c759"
        case .purple: return "#af52de"
        case .blue: return "#0a84ff"
        case .yellow: return "#ffcc00"
        case .red: return "#ff3b30"
        case .orange: return "#ff9500"
        }
    }
}

struct FinderTag {
    let name: String
    let color: FinderTagColor
}

protocol TagReader {
    func tags(for url: URL) -> [FinderTag]
}

enum TagReaderKindBridge {
    static func make(_ kind: WorkbenchConfiguration.TagReaderKind) -> TagReader {
        switch kind {
        case .extendedAttributes: return ExtendedAttributeTagReader()
        case .metadataItem: return MetadataItemTagReader()
        }
    }
}

extension WorkbenchConfiguration.TagReaderKind {
    func makeReader() -> TagReader {
        TagReaderKindBridge.make(self)
    }
}

/// 方案 A：读取 com.apple.metadata:_kMDItemUserTags 扩展属性。
struct ExtendedAttributeTagReader: TagReader {
    private static let attributeName = "com.apple.metadata:_kMDItemUserTags"

    func tags(for url: URL) -> [FinderTag] {
        let path = url.path
        let length = getxattr(path, Self.attributeName, nil, 0, 0, XATTR_NOFOLLOW)
        guard length > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: Int(length))
        let read = getxattr(path, Self.attributeName, &buffer, length, 0, XATTR_NOFOLLOW)
        guard read > 0 else { return [] }
        guard let names = try? PropertyListSerialization.propertyList(from: Data(buffer), options: [], format: nil) as? [String] else {
            return []
        }
        return names.map(Self.parse)
    }

    /// Finder 把颜色写在标签名后面："红色\n6"。
    static func parse(_ raw: String) -> FinderTag {
        if let newline = raw.lastIndex(of: "\n") {
            let name = String(raw[..<newline])
            let number = Int(raw[raw.index(after: newline)...]) ?? 0
            return FinderTag(name: name, color: FinderTagColor(rawValue: number) ?? .none)
        }
        return FinderTag(name: raw, color: .none)
    }
}
