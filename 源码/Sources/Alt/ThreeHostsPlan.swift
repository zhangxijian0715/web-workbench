import Foundation

/// 备选方案 C：生成 hosts 映射方案，供需要“完全不改页面”的场景手工使用。
/// 把 Three.js 常用 CDN 域名指向本机，再由本机 HTTPS 镜像提供服务。
/// 本文件只生成文本，不修改系统文件。
enum ThreeHostsPlan {
    static let knownHosts = [
        "cdn.jsdelivr.net",
        "unpkg.com",
        "cdnjs.cloudflare.com",
        "raw.githubusercontent.com",
        "threejs.org"
    ]

    struct Plan {
        let hosts: [String]
        let mirrorPort: Int
    }

    static func make(mirror: ThreeMirrorController, port: Int = 8765) -> Plan {
        var hosts: Set<String> = []
        for entry in mirror.manifest.entries.values {
            if let url = URL(string: entry.remote), let host = url.host { hosts.insert(host) }
        }
        for host in knownHosts where hosts.isEmpty { hosts.insert(host) }
        return Plan(hosts: hosts.sorted(), mirrorPort: port)
    }

    /// hosts 文件片段。
    static func hostsSnippet(_ plan: Plan) -> String {
        let lines = plan.hosts.map { "127.0.0.1 \($0)" }
        return (["# 网页工作台 Three.js 离线镜像"] + lines).joined(separator: "\n")
    }

    /// 需要启动的本机 HTTPS 镜像说明。
    static func reverseProxySnippet(_ plan: Plan) -> String {
        plan.hosts.map { host in
            """
            server {
              listen 443 ssl;
              server_name \(host);
              location / {
                proxy_pass http://127.0.0.1:\(plan.mirrorPort)/__three/\(host)/;
              }
            }
            """
        }.joined(separator: "\n")
    }
}
