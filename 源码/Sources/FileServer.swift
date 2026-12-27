import AppKit
import Foundation

/// 寻找可用的 python3，优先使用系统自带版本，不依赖 Homebrew。
enum PythonLocator {
    private static let commandLineTools = "/Library/Developer/CommandLineTools/usr/bin/python3"
    private static let candidates = ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"]

    static var executable: String? {
        for candidate in candidates {
            guard FileManager.default.isExecutableFile(atPath: candidate) else { continue }
            if candidate == "/usr/bin/python3" && !FileManager.default.fileExists(atPath: commandLineTools) {
                continue
            }
            return candidate
        }
        return nil
    }
}

/// 用 BSD 套接字探测端口是否空闲，以及谁占用了端口。
enum PortProbe {
    struct Listener {
        let command: String
        let pid: Int
        let user: String
        let fullCommand: String
    }

    static func isFree(_ port: Int) -> Bool {
        let descriptor = socket(PF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }

        var reuse: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return bind(descriptor, address) == 0
    }

    /// 让系统随机分配一个空闲端口。
    static func freePort() -> Int? {
        let descriptor = socket(PF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        guard bind(descriptor, address) == 0 else { return nil }

        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let status = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        guard status == 0 else { return nil }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    static func listeners(of port: Int) -> [Listener] {
        let output = run("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN"])
        var result: [Listener] = []
        for line in output.split(separator: "\n").dropFirst() {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard fields.count >= 3, let pid = Int(fields[1]) else { continue }
            let fullCommand = run("/bin/ps", ["-p", String(pid), "-o", "command="]).trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(Listener(command: fields[0], pid: pid, user: fields[2], fullCommand: fullCommand))
        }
        return result
    }

    private static func bind(_ descriptor: Int32, _ address: sockaddr_in) -> Int32 {
        withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.bind(descriptor, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    private static func run(_ executable: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}

/// 把 Python 脚本和网页资源同步到应用支持目录。
/// 这样即使 App 在运行中被移动或删除，已经复制出去的脚本仍能继续工作。
enum RuntimeResources {
    static let directory = AppLog.stateDirectory.appendingPathComponent("runtime", isDirectory: true)
    private static let files = ["server.py", "threejs_offline.py", "home.html", "browser.html", "logs.html"]

    static func prepare() {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let resourceURL = Bundle.main.resourceURL else { return }

        for name in files {
            let source = resourceURL.appendingPathComponent(name)
            let destination = directory.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: source.path) else { continue }

            if let sourceData = try? Data(contentsOf: source),
               let destinationData = try? Data(contentsOf: destination),
               sourceData == destinationData {
                continue
            }
            try? fileManager.removeItem(at: destination)
            try? fileManager.copyItem(at: source, to: destination)
        }
    }

    static func serverScript() -> URL? {
        scriptURL("server.py")
    }

    static func mirrorScript() -> URL? {
        scriptURL("threejs_offline.py")
    }

    private static func scriptURL(_ name: String) -> URL? {
        let runtime = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: runtime.path) { return runtime }
        return Bundle.main.url(forResource: (name as NSString).deletingPathExtension,
                               withExtension: (name as NSString).pathExtension)
    }
}

/// 负责启动、停止 Python 文件服务，并记录端口。
final class FileServer {
    private(set) var port = 0
    private var process: Process?

    static let preferredPort = 8765

    var isRunning: Bool { process?.isRunning ?? false }

    var homeURL: URL? {
        guard isRunning else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/")
    }

    var logsURL: URL? {
        guard isRunning else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/__logs")
    }

    func browserURL(for fileURL: URL) -> URL? {
        guard isRunning else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        components.path = "/files"
        components.queryItems = [
            URLQueryItem(name: "path", value: fileURL.deletingLastPathComponent().path),
            URLQueryItem(name: "select", value: fileURL.lastPathComponent),
        ]
        return components.url
    }

    func start(completion: @escaping (Bool) -> Void) {
        if isRunning {
            completion(true)
            return
        }

        guard let python = PythonLocator.executable else {
            UI.alert(.warning, title: "找不到 Python", text: "需要系统自带的 python3。请在终端运行 xcode-select --install 后重试。", buttons: ["好"])
            completion(false)
            return
        }
        guard let script = RuntimeResources.serverScript(),
              FileManager.default.fileExists(atPath: script.path) else {
            UI.alert(.warning, title: "安装包不完整", text: "找不到文件服务脚本 server.py。请完全退出网页工作台，把整个「网页工作台.app」重新拷贝到「应用程序」文件夹后再打开。", buttons: ["好"])
            AppLog.write("错误", "缺少 server.py，Bundle 路径 \(Bundle.main.bundlePath)，运行时目录 \(RuntimeResources.directory.path)")
            completion(false)
            return
        }
        guard let chosenPort = choosePort() else {
            completion(false)
            return
        }

        if !FileManager.default.fileExists(atPath: AppLog.file.path) {
            FileManager.default.createFile(atPath: AppLog.file.path, contents: nil)
        }
        let output = try? FileHandle(forUpdating: AppLog.file)
        _ = try? output?.seekToEnd()

        let child = Process()
        child.executableURL = URL(fileURLWithPath: python)
        child.arguments = [script.path, "--port", String(chosenPort), "--state-dir", AppLog.stateDirectory.path]
        child.standardOutput = output
        child.standardError = output
        child.terminationHandler = { [weak self] finished in
            DispatchQueue.main.async {
                guard let self, self.process === finished else { return }
                self.process = nil
                AppLog.write("信息", "文件服务进程已退出，状态码 \(finished.terminationStatus)")
            }
        }

        do {
            try child.run()
        } catch {
            UI.alert(.warning, title: "文件服务未能启动", text: error.localizedDescription, buttons: ["好"])
            completion(false)
            return
        }

        process = child
        port = chosenPort
        AppLog.write("信息", "启动文件服务，端口 \(chosenPort)")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let healthy = FileServer.waitUntilHealthy(port: chosenPort, seconds: 5)
            DispatchQueue.main.async {
                guard let self else { return }
                if healthy {
                    AppLog.write("成功", "文件服务启动成功，地址 http://127.0.0.1:\(chosenPort)/")
                } else {
                    self.stop()
                    AppLog.write("错误", "文件服务未能在 5 秒内启动")
                }
                completion(healthy)
            }
        }
    }

    func stop() {
        guard let child = process else { return }
        if child.isRunning, let url = URL(string: "http://127.0.0.1:\(port)/__shutdown") {
            let semaphore = DispatchSemaphore(value: 0)
            URLSession.shared.dataTask(with: url) { _, _, _ in semaphore.signal() }.resume()
            _ = semaphore.wait(timeout: .now() + 1)
        }

        let deadline = Date().addingTimeInterval(2)
        while child.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if child.isRunning {
            child.terminate()
            let killDeadline = Date().addingTimeInterval(1)
            while child.isRunning && Date() < killDeadline {
                Thread.sleep(forTimeInterval: 0.1)
            }
            if child.isRunning {
                kill(child.processIdentifier, SIGKILL)
            }
        }

        process = nil
        AppLog.write("信息", "文件服务已停止")
    }

    private static func waitUntilHealthy(port: Int, seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        let url = URL(string: "http://127.0.0.1:\(port)/__health")!
        while Date() < deadline {
            let semaphore = DispatchSemaphore(value: 0)
            var healthy = false
            var request = URLRequest(url: url)
            request.timeoutInterval = 1
            URLSession.shared.dataTask(with: request) { _, response, _ in
                healthy = (response as? HTTPURLResponse)?.statusCode == 200
                semaphore.signal()
            }.resume()
            _ = semaphore.wait(timeout: .now() + 1.5)
            if healthy { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    /// 首选端口被占用时，说明占用者并让用户换端口。
    private func choosePort() -> Int? {
        if PortProbe.isFree(Self.preferredPort) {
            return Self.preferredPort
        }

        UI.activate()
        defer { UI.deactivate() }

        var suggestion = PortProbe.freePort() ?? Self.preferredPort
        while true {
            let listeners = PortProbe.listeners(of: Self.preferredPort)
            let detail = listeners.isEmpty
                ? "端口 \(Self.preferredPort) 被其他程序占用。"
                : listeners.map { "\($0.command)，进程编号 \($0.pid)，用户 \($0.user)\n\($0.fullCommand)" }.joined(separator: "\n")

            let busy = NSAlert()
            busy.alertStyle = .warning
            busy.messageText = "端口 \(Self.preferredPort) 已被占用"
            busy.informativeText = detail
            busy.addButton(withTitle: "换个端口")
            busy.addButton(withTitle: "复制关闭命令")
            busy.addButton(withTitle: "取消")

            switch busy.runModal() {
            case .alertFirstButtonReturn:
                let input = NSAlert()
                input.messageText = "输入文件服务使用的端口"
                input.addButton(withTitle: "启动")
                input.addButton(withTitle: "取消")
                let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
                field.stringValue = String(suggestion)
                input.accessoryView = field
                input.window.initialFirstResponder = field
                guard input.runModal() == .alertFirstButtonReturn,
                      let value = Int(field.stringValue.trimmingCharacters(in: .whitespaces)),
                      (1...65535).contains(value) else {
                    UI.alert(.warning, title: "端口无效", text: "请输入 1 到 65535 之间的数字。", buttons: ["好"])
                    continue
                }
                if PortProbe.isFree(value) {
                    return value
                }
                suggestion = PortProbe.freePort() ?? value
                UI.alert(.warning, title: "端口 \(value) 也被占用", text: "已为你填入一个新的空闲端口。", buttons: ["好"])
            case .alertSecondButtonReturn:
                let pids = Set(listeners.map { String($0.pid) })
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("kill -9 " + pids.sorted().joined(separator: " "), forType: .string)
                UI.alert(.informational, title: "已复制", text: "关闭命令已复制到剪贴板。", buttons: ["好"])
            default:
                return nil
            }
        }
    }
}
