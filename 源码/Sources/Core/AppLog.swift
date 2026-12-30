import Foundation

/// 日志写入 Application Support/workbench.log，同时输出到 stderr。
enum AppLog {
    private static let queue = DispatchQueue(label: "local.web-workbench.log")
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    enum Level: String {
        case info = "INFO"
        case warn = "WARN"
        case error = "ERR"
    }

    static func info(_ message: String) { write(.info, message) }
    static func warn(_ message: String) { write(.warn, message) }
    static func error(_ message: String) { write(.error, message) }

    static func write(_ level: Level, _ message: String) {
        let line = "\(formatter.string(from: Date())) [\(level.rawValue)] \(message)\n"
        queue.async {
            let path = WorkbenchConfiguration.shared.logFile.path
            if FileManager.default.fileExists(atPath: path) == false {
                FileManager.default.createFile(atPath: path, contents: nil)
            }
            FileHandle(forWritingAtPath: path).map { handle in
                handle.seekToEndOfFile()
                handle.write(line.data(using: .utf8)!)
                try? handle.close()
            }
            FileHandle.standardError.write(line.data(using: .utf8)!)
        }
    }

    static func readTail(limit: Int = 200) -> [String] {
        guard let text = try? String(contentsOf: WorkbenchConfiguration.shared.logFile, encoding: .utf8) else {
            return []
        }
        return Array(text.split(separator: "\n", omittingEmptySubsequences: true).suffix(limit).map(String.init))
    }
}
