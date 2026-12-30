import Foundation

/// 镜像清单：记录远程地址与本地文件的对应关系。
struct ThreeManifest: Codable {
    struct Entry: Codable {
        let remote: String
        let local: String
        let version: String?
        let updatedAt: Date
    }

    var entries: [String: Entry] = [:]
    var lastScan: Date?
    var scannedFiles: Int = 0
    var scannedSources: [String] = []
}

/// Three.js 镜像控制器：首次运行扫描主目录，下载；随本地服务一起启动。
final class ThreeMirrorController {
    enum State: String {
        case idle = "Three.js 镜像未开始"
        case scanning = "正在扫描 HTML 文件里的 Three.js"
        case downloading = "正在下载 Three.js 镜像"
        case ready = "Three.js 镜像就绪"
        case offline = "断网，Three.js 使用本地镜像"
        case failed = "Three.js 镜像出错"
        case stopped = "Three.js 镜像已停止"
    }

    private let mirrorDirectory: URL
    private let queue = DispatchQueue(label: "local.web-workbench.three", qos: .utility)
    private let stateQueue = DispatchQueue(label: "local.web-workbench.three.state")
    private(set) var state: State = .idle
    private(set) var manifest = ThreeManifest()
    private(set) var isRunning = false
    private var stateChange: ((State) -> Void)?
    let downloader: ThreeDownloader

    init(mirrorDirectory: URL) {
        self.mirrorDirectory = mirrorDirectory
        self.downloader = ThreeDownloader(mirrorDirectory: mirrorDirectory)
        manifest = Self.loadManifest(from: mirrorDirectory)
    }

    var statusText: String {
        let count = manifest.entries.count
        switch state {
        case .idle, .stopped: return "\(state.rawValue)（\(count) 个文件）"
        default: return state.rawValue
        }
    }

    var manifestURL: URL { mirrorDirectory.appendingPathComponent("manifest.json") }
    private var isFirstRun: Bool { manifest.lastScan == nil }

    func setState(_ new: State) {
        stateQueue.sync { state = new }
        stateChange?(new)
    }

    func start() {
        isRunning = true
        if isFirstRun {
            scanAndDownload()
        } else {
            setState(.ready)
        }
    }

    func stop() {
        isRunning = false
        setState(.stopped)
    }

    func rescan() {
        scanAndDownload()
    }

    private func scanAndDownload() {
        guard isRunning else { return }
        setState(.scanning)
        let home = WorkbenchConfiguration.shared.homeDirectory
        let scanner = ThreeScanner(root: home)
        queue.async { [weak self] in
            guard let self else { return }
            let result = scanner.scan()
            self.setState(.downloading)
            self.downloader.download(result.references) { [weak self] outcome in
                guard let self else { return }
                self.stateQueue.sync {
                    for local in outcome.downloaded {
                        let relative = PathResolver.relativePathFromHome(local) ?? local.lastPathComponent
                        let remote = self.remoteForLocal(local)
                        self.manifest.entries[remote] = ThreeManifest.Entry(remote: remote, local: relative, version: nil, updatedAt: Date())
                    }
                    self.manifest.lastScan = Date()
                    self.manifest.scannedFiles = result.scannedFiles
                    self.manifest.scannedSources = Array(Set(result.references.map { $0.source.path })).sorted()
                }
                self.saveManifest()
                self.setState(.ready)
                AppLog.info("three mirror: scanned \(result.scannedFiles) files, downloaded \(outcome.downloaded.count), failed \(outcome.failed.count)")
            }
        }
    }

    private func remoteForLocal(_ local: URL) -> String {
        let relative = PathResolver.relativePathFromHome(local) ?? local.path
        let marker = "ThreeMirror/"
        guard let range = relative.range(of: marker) else { return local.absoluteString }
        let hostAndPath = String(relative[range.upperBound...])
        let parts = hostAndPath.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return "https://" + hostAndPath }
        return "https://\(parts[0])\(parts[1])"
    }

    // MARK: - 清单

    static func loadManifest(from directory: URL) -> ThreeManifest {
        let url = directory.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(ThreeManifest.self, from: data) else {
            return ThreeManifest()
        }
        return manifest
    }

    func saveManifest() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        stateQueue.sync {
            if let data = try? encoder.encode(manifest) {
                try? data.write(to: manifestURL, options: .atomic)
            }
        }
    }

    func statusDictionary() -> [String: Any] {
        stateQueue.sync {
            [
                "state": state.rawValue,
                "running": isRunning,
                "files": manifest.entries.count,
                "scanned": manifest.scannedFiles,
                "last_scan": manifest.lastScan.map { ISO8601DateFormatter().string(from: $0) } ?? ""
            ]
        }
    }

    /// 把远程地址映射为本地镜像文件（存在才返回）。
    func localFile(for remote: URL) -> URL? {
        let candidate = downloader.localURL(for: remote)
        if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        for entry in manifest.entries.values where entry.remote == remote.absoluteString {
            let url = PathResolver.expand(entry.local)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// 本地镜像地址对应的文件。
    func localFile(forMirrorPath path: String) -> URL? {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let parts = trimmed.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { return nil }
        let url = parts.reduce(mirrorDirectory) { $0.appendingPathComponent($1) }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// 远程地址转为本地服务地址。
    func mirrorAddress(for remote: URL) -> String? {
        guard localFile(for: remote) != nil else { return nil }
        return downloader.mirrorPath(for: remote)
    }
}
