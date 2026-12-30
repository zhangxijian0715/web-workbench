import Foundation

/// 问候语：早上、上午、中午、下午、晚上。
enum Greeting {
    static func word(for date: Date = Date(), calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        switch hour {
        case 5..<9: return "早上好"
        case 9..<11: return "上午好"
        case 11..<13: return "中午好"
        case 13..<18: return "下午好"
        default: return "晚上好"
        }
    }

    static func full(for date: Date = Date()) -> String {
        "\(word(for: date))！Hahah"
    }

    struct Shortcut {
        let title: String
        let url: String
        /// 本地图标名（仅本地项使用，如 folder）。
        let icon: String
        let kind: String
        /// 手动指定的图标候选地址，按顺序尝试；为空时由服务自动从网站发现。
        var iconHints: [String] = []
        /// 打包在网页资源里的本地图标文件名，优先于在线获取。
        var localIcon: String? = nil

        /// 主页实际使用的图标地址。
        var iconSource: String {
            if kind == "website" {
                if let localIcon { return "/__static/icons/\(localIcon)" }
                if let site = URL(string: url) { return SiteIconResolver.iconPath(forSite: site.absoluteString) }
            }
            return icon
        }
    }

    /// 主页下方的快捷链接。网站类在断网时由前端隐藏。
    static let websiteShortcuts: [Shortcut] = [
        Shortcut(title: "GitHub", url: "https://github.com", icon: "", kind: "website", iconHints: [
            "https://github.githubassets.com/favicons/favicon.svg",
            "https://github.githubassets.com/favicons/favicon.png"
        ]),
        Shortcut(title: "B 站", url: "https://www.bilibili.com", icon: "", kind: "website", localIcon: "bilibili.svg"),
        Shortcut(title: "妖精论坛", url: "https://www.yjlt.top", icon: "", kind: "website", iconHints: ["https://www.yjlt.top/assets/img/favicon.png"])
    ]

    static let fileShortcut = Shortcut(title: "文件", url: "/files", icon: "folder", kind: "local")

    static var allShortcuts: [Shortcut] {
        websiteShortcuts + [fileShortcut]
    }
}
