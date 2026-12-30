import Foundation

/// 检查 HTML 在 file:// 协议下能否正常运行。
struct HTMLInspection {
    struct Feature {
        let key: String
        let title: String
        let weight: Int
        let reason: String
        let line: Int?
    }

    var features: [Feature]
    let score: Int
    let verdict: Verdict

    enum Verdict: String {
        case needsServer
        case firefoxFine
    }

    var needsServer: Bool { verdict == .needsServer }
    var summary: String {
        features.map { $0.title }.joined(separator: "，")
    }
}

/// 方案 A：正则特征 + 加权评分。
struct HTMLInspector {
    let threshold: Int
    let sampleLimit: Int

    init(threshold: Int = 40, sampleLimit: Int = 4 * 1024 * 1024) {
        self.threshold = threshold
        self.sampleLimit = sampleLimit
    }

    struct Rule {
        let key: String
        let title: String
        let pattern: String
        let weight: Int
        let reason: String
        let options: NSRegularExpression.Options

        var regex: NSRegularExpression { try! NSRegularExpression(pattern: pattern, options: options) }
    }

    static let rules: [Rule] = [
        Rule(key: "module", title: "ES Module", pattern: #"<script[^>]*type\s*=\s*["']module["']"#, weight: 60,
             reason: "file:// 下浏览器会拦截模块脚本", options: [.caseInsensitive]),
        Rule(key: "import", title: "import 语句", pattern: #"(?m)^\s*import\s+[^;]*\s+from\s+["']\.{0,2}/?[^"']*["']"#, weight: 60,
             reason: "相对路径的 import 在 file:// 下会触发跨域限制", options: []),
        Rule(key: "dynamicImport", title: "动态 import", pattern: #"\bimport\s*\(\s*["'][^"']+["']\s*\)"#, weight: 50,
             reason: "动态加载模块在 file:// 下会被阻止", options: []),
        Rule(key: "fetch", title: "fetch 请求", pattern: #"\bfetch\s*\(\s*(?!["'`]https?:)(?!["'`]//)["'`][^"'`]+["'`]"#, weight: 50,
             reason: "file:// 下读取本地文件会被拦截", options: []),
        Rule(key: "xhr", title: "XMLHttpRequest", pattern: #"\bXMLHttpRequest\b"#, weight: 40,
             reason: "本地文件读取受同源策略限制", options: []),
        Rule(key: "worker", title: "Web Worker", pattern: #"\bnew\s+(?:Shared)?Worker\s*\("#, weight: 60,
             reason: "file:// 下无法创建 Worker", options: []),
        Rule(key: "serviceWorker", title: "Service Worker", pattern: #"\bserviceWorker\s*\.\s*register\b|\bnavigator\s*\.\s*serviceWorker\b"#, weight: 70,
             reason: "Service Worker 只能运行在 http:// 或 https:// 下", options: []),
        Rule(key: "history", title: "history.pushState", pattern: #"\bhistory\s*\.\s*pushState\b|\bhistory\s*\.\s*replaceState\b"#, weight: 40,
             reason: "file:// 下修改历史记录会报错", options: []),
        Rule(key: "storage", title: "本地存储", pattern: #"\b(?:localStorage|sessionStorage)\b"#, weight: 10,
             reason: "Firefox 允许 file:// 使用本地存储，但作用域与其它页面隔离", options: []),
        Rule(key: "indexeddb", title: "IndexedDB", pattern: #"\bindexedDB\b"#, weight: 10,
             reason: "Firefox 允许 file:// 使用 IndexedDB", options: []),
        Rule(key: "beacon", title: "sendBeacon", pattern: #"\bnavigator\s*\.\s*sendBeacon\b"#, weight: 20,
             reason: "file:// 下发送请求受限", options: []),
        Rule(key: "clipboard", title: "剪贴板", pattern: #"\bnavigator\s*\.\s*clipboard\b"#, weight: 5,
             reason: "需要用户手势，file:// 下通常可用", options: []),
        Rule(key: "fullscreen", title: "全屏", pattern: #"\brequestFullscreen\b"#, weight: 0,
             reason: "需要用户手势，file:// 下可用", options: []),
        Rule(key: "websocket", title: "WebSocket", pattern: #"\bnew\s+WebSocket\s*\("#, weight: 15,
             reason: "可连接外部服务，但部分环境限制来源", options: []),
        Rule(key: "crossorigin", title: "crossorigin 属性", pattern: #"\bcrossorigin\s*="#, weight: 15,
             reason: "file:// 来源为 null，跨域校验可能失败", options: [.caseInsensitive]),
        Rule(key: "geo", title: "定位", pattern: #"\bgeolocation\b"#, weight: 10,
             reason: "file:// 下定位权限受限", options: []),
        Rule(key: "camera", title: "摄像头或麦克风", pattern: #"\bgetUserMedia\b"#, weight: 20,
             reason: "file:// 下媒体权限可能被拒绝", options: [])
    ]

    func inspect(url: URL) -> HTMLInspection {
        guard let text = PathResolver.readText(at: url, limit: sampleLimit) else {
            return HTMLInspection(features: [], score: 0, verdict: .firefoxFine)
        }
        return inspect(text: text)
    }

    func inspect(text: String) -> HTMLInspection {
        var features: [HTMLInspection.Feature] = []
        var seen: Set<String> = []
        let body = stripComments(text)
        for rule in Self.rules {
            let range = NSRange(body.startIndex..., in: body)
            guard let match = rule.regex.firstMatch(in: body, range: range) else { continue }
            if seen.contains(rule.key) { continue }
            seen.insert(rule.key)
            var line: Int?
            if let matchRange = Range(match.range, in: body) {
                line = body[..<matchRange.lowerBound].filter { $0 == "\n" }.count + 1
            }
            features.append(HTMLInspection.Feature(key: rule.key, title: rule.title, weight: rule.weight, reason: rule.reason, line: line))
        }
        let score = features.reduce(0) { $0 + $1.weight }
        let verdict: HTMLInspection.Verdict = score >= threshold ? .needsServer : .firefoxFine
        return HTMLInspection(features: features, score: score, verdict: verdict)
    }

    private func stripComments(_ text: String) -> String {
        let block = try! NSRegularExpression(pattern: #"<!--[\s\S]*?-->"#, options: [])
        let jsBlock = try! NSRegularExpression(pattern: #"/\*[\s\S]*?\*/"#, options: [])
        let line = try! NSRegularExpression(pattern: #"(?m)^\s*//.*$"#, options: [])
        var result = text
        for regex in [block, jsBlock, line] {
            result = regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "")
        }
        return result
    }
}

/// 方案 B：白名单法。只有明确安全的内容才直接用 Firefox 打开，其它一律提示。
struct HTMLStrictInspector {
    let allowedInlineScore: Int

    init(allowedInlineScore: Int = 15) {
        self.allowedInlineScore = allowedInlineScore
    }

    func inspect(text: String) -> HTMLInspection {
        let result = HTMLInspector(threshold: allowedInlineScore).inspect(text: text)
        return result
    }
}
