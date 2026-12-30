import Foundation

/// 方案 B：服务端渲染主页。所有数据直接写进 HTML，不依赖前端请求。
struct HomePageRenderer {
    let context: WorkbenchContext

    func render(date: Date = Date()) -> HTTPResponse {
        let paletteName = UserDefaults.standard.string(forKey: "palette") ?? "hue"
        let palette = DailyPalette.palette(named: paletteName, for: date)
        let poem = PoemLibrary.poem(for: date)
        let greeting = Greeting.full(for: date)
        let task = DailyTasks.taskForTomorrow(of: date)
        let online = context.isOnline

        var shortcuts: [String] = []
        for item in Greeting.websiteShortcuts where online {
            shortcuts.append(card(item))
        }
        shortcuts.append(card(Greeting.fileShortcut))

        let lines = poem.lines.map { "<p>\(escape($0))</p>" }.joined(separator: "\n")
        let taskHTML = task.map { "<div class=\"task\">明天：\(escape($0.title))</div>" } ?? ""

        let html = """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>主页</title>
        <link rel="stylesheet" href="/__static/shared.css">
        <style>
        :root { --bg: \(palette.background); --text: \(palette.text); --muted: \(palette.muted); --card: \(palette.card); --border: \(palette.border); --hover: \(palette.border); }
        body { display: flex; flex-direction: column; align-items: center; background: var(--bg); color: var(--text); margin: 0; }
        .home-main { width: min(820px, 92vw); margin: auto; padding: 36px 0; text-align: center; }
        .greeting { margin: 0 0 22px; font-size: clamp(28px, 3.8vw, 42px); font-weight: 400; letter-spacing: 0.04em; }
        .poem-lines { margin: 0 auto; max-width: 760px; font-size: clamp(15px, 1.7vw, 19px); line-height: 1.9; white-space: pre-wrap; }
        .poem-source { margin: 10px 0 0; color: var(--muted); font-size: 13px; }
        .task { display: inline-block; margin-top: 22px; padding: 5px 14px; border-radius: 6px; background: var(--hover); font-size: 14px; }
        .shortcuts { display: flex; justify-content: center; flex-wrap: wrap; gap: 14px; margin-top: 34px; }
        .shortcut { display: flex; flex-direction: column; align-items: center; width: 116px; padding: 14px 10px 12px; border: 1px solid var(--border); border-radius: 8px; background: var(--card); text-decoration: none; color: inherit; }
        .shortcut-icon { width: 42px; height: 42px; margin-bottom: 8px; display: flex; align-items: center; justify-content: center; }
        .shortcut-icon img, .shortcut-icon svg { width: 42px; height: 42px; }
        .shortcut-title { font-size: 14px; }
        </style>
        </head>
        <body class="home">
        <main class="home-main">
        <h1 class="greeting">\(escape(greeting))</h1>
        <section class="poem">
        <div class="poem-lines">\(lines)</div>
        <div class="poem-source">\(escape(poem.attribution))</div>
        </section>
        \(taskHTML)
        <nav class="shortcuts">
        \(shortcuts.joined(separator: "\n"))
        </nav>
        </main>
        </body>
        </html>
        """
        return .html(html).withCachePolicy("no-store")
    }

    private func card(_ item: Greeting.Shortcut) -> String {
        let icon: String
        if item.iconSource.hasPrefix("/") || item.iconSource.hasPrefix("http") {
            icon = "<img src=\"\(escape(item.iconSource))\" alt=\"\" width=\"40\" height=\"40\">"
        } else {
            icon = "<span class=\"icon-glyph\" data-icon=\"\(escape(item.icon))\"></span>"
        }
        let external = item.kind == "website" ? " target=\"_blank\" rel=\"noopener\"" : ""
        return """
        <a class="shortcut" href="\(escape(item.url))"\(external)>
        <span class="shortcut-icon">\(icon)</span>
        <span class="shortcut-title">\(escape(item.title))</span>
        </a>
        """
    }

    private func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
