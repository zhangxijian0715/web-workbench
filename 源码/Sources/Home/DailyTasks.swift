import Foundation

/// 每日要做的事。任务在前一天展示。
enum DailyTasks {
    struct Item {
        let weekday: Int
        let title: String

        var weekdayName: String {
            Calendar.current.weekdaySymbols[weekday - 1]
        }
    }

    static let all: [Item] = [
        Item(weekday: 2, title: "戴红领巾，穿长裤，给老师展示周更英语作文"),
        Item(weekday: 4, title: "值日"),
        Item(weekday: 5, title: "统计学委分数"),
        Item(weekday: 6, title: "换新的零钱")
    ]

    /// 传入“今天”的日期，返回明天要显示的任务；没有则返回 nil。
    static func taskForTomorrow(of date: Date = Date(), calendar: Calendar = .current) -> Item? {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
        let weekday = calendar.component(.weekday, from: tomorrow)
        return all.first { $0.weekday == weekday }
    }

    /// 备选：按“今天”直接显示今天的任务。
    static func taskForToday(of date: Date = Date(), calendar: Calendar = .current) -> Item? {
        let weekday = calendar.component(.weekday, from: date)
        return all.first { $0.weekday == weekday }
    }

    static func dictionary(for item: Item) -> [String: Any] {
        ["weekday": item.weekday, "weekday_name": item.weekdayName, "title": item.title]
    }
}
