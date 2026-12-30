import Foundation

/// 背景色：每天变化。提供三种备选算法。
enum DailyPalette {
    struct Palette {
        let background: String
        let text: String
        let muted: String
        let card: String
        let border: String

        var dictionary: [String: String] {
            ["background": background, "text": text, "muted": muted, "card": card, "border": border]
        }
    }

    /// 方案 A：按星期取一组固定搭配。
    static let weekdayPalettes: [Palette] = [
        Palette(background: "#f4f1ea", text: "#4b4a57", muted: "#8a8794", card: "#ffffff", border: "#e6e2d8"),
        Palette(background: "#eef3f7", text: "#3f4a5a", muted: "#8792a3", card: "#ffffff", border: "#dde5ee"),
        Palette(background: "#f1f5ec", text: "#3f4f3c", muted: "#8a9884", card: "#ffffff", border: "#e1e8dc"),
        Palette(background: "#f8f0ea", text: "#5a443f", muted: "#a38b82", card: "#ffffff", border: "#eee0d7"),
        Palette(background: "#f5eef5", text: "#4d3f52", muted: "#9582a0", card: "#ffffff", border: "#e9dfea"),
        Palette(background: "#fbf6e4", text: "#5a5033", muted: "#a49a6f", card: "#ffffff", border: "#f0e8cd"),
        Palette(background: "#eef5f5", text: "#3e5452", muted: "#7f9895", card: "#ffffff", border: "#dbe8e7")
    ]

    static func weekdayPalette(for date: Date = Date()) -> Palette {
        let weekday = Calendar.current.component(.weekday, from: date)
        return weekdayPalettes[(weekday - 1) % weekdayPalettes.count]
    }

    /// 方案 B：按季节在色相环上取色，春绿、夏黄、秋红、冬白，季节内每天轻微变化。
    static func huePalette(for date: Date = Date()) -> Palette {
        let calendar = Calendar.current
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let daysInMonth = calendar.range(of: .day, in: .month, for: date)?.count ?? 30

        // 季节序号：0 春 1 夏 2 秋 3 冬；季节内月份位置 0..2
        let (season, monthInSeason): (Int, Double) = {
            switch month {
            case 3, 4, 5: return (0, Double(month - 3))
            case 6, 7, 8: return (1, Double(month - 6))
            case 9, 10, 11: return (2, Double(month - 9))
            case 12: return (3, 0)
            case 1: return (3, 1)
            default: return (3, 2)
            }
        }()
        let progress = min(1, (monthInSeason + Double(day - 1) / Double(daysInMonth)) / 3)

        let hue: Double
        let saturation: Double
        let backgroundLightness: Double
        switch season {
        case 0: // 春：绿
            hue = 100 + 30 * progress
            saturation = 30
            backgroundLightness = 94
        case 1: // 夏：黄
            hue = 46 + 8 * progress
            saturation = 42
            backgroundLightness = 93
        case 2: // 秋：红
            hue = 8 + 12 * progress
            saturation = 38
            backgroundLightness = 93
        default: // 冬：近白，略带冷灰
            hue = 210
            saturation = 8
            backgroundLightness = 96
        }

        let background = hsl(hue: hue, saturation: saturation, lightness: backgroundLightness)
        let card = hsl(hue: hue, saturation: saturation * 0.45, lightness: 98)
        let border = hsl(hue: hue, saturation: saturation * 0.6, lightness: 88)
        let text = hsl(hue: hue, saturation: saturation * 0.55, lightness: 28)
        let muted = hsl(hue: hue, saturation: saturation * 0.4, lightness: 50)
        return Palette(background: background, text: text, muted: muted, card: card, border: border)
    }

    /// 方案 C：按日期哈希在预设颜色里选。
    static let seedColors = ["#f4f1ea", "#eef3f7", "#f1f5ec", "#f8f0ea", "#f5eef5", "#fbf6e4", "#eef5f5", "#f3f0f8", "#f0f4f8"]
    static let seedTexts = ["#4b4a57", "#3f4a5a", "#3f4f3c", "#5a443f", "#4d3f52", "#5a5033", "#3e5452", "#46405a", "#3a4a5c"]

    static func hashedPalette(for date: Date = Date()) -> Palette {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let key = formatter.string(from: date)
        var hash: UInt32 = 2166136261
        for byte in key.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16777619
        }
        let index = Int(hash) % seedColors.count
        return Palette(background: seedColors[index], text: seedTexts[index], muted: "#8a8794", card: "#ffffff", border: "#e4e2dd")
    }

    static func palette(named name: String, for date: Date = Date()) -> Palette {
        switch name {
        case "hue": return huePalette(for: date)
        case "hash": return hashedPalette(for: date)
        default: return weekdayPalette(for: date)
        }
    }

    private static func hsl(hue: Double, saturation: Double, lightness: Double) -> String {
        let s = saturation / 100
        let l = lightness / 100
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs((hue / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        var r: Double = 0, g: Double = 0, b: Double = 0
        switch hue {
        case ..<60: (r, g, b) = (c, x, 0)
        case 60..<120: (r, g, b) = (x, c, 0)
        case 120..<180: (r, g, b) = (0, c, x)
        case 180..<240: (r, g, b) = (0, x, c)
        case 240..<300: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        func channel(_ value: Double) -> String {
            let scaled = Int(round((value + m) * 255))
            return String(format: "%02x", min(255, max(0, scaled)))
        }
        return "#" + channel(r) + channel(g) + channel(b)
    }
}
