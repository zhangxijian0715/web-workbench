import Foundation

/// 已解析的 HTTP 请求。
struct HTTPRequest {
    let method: String
    let rawPath: String
    let path: String
    let query: [String: String]
    let headers: [String: String]
    let body: Data

    var isHead: Bool { method == "HEAD" }
    var isGet: Bool { method == "GET" || method == "HEAD" }

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }

    var wantsRange: Bool { header("range") != nil }

    static func parse(method: String, target: String, headers: [String: String], body: Data) -> HTTPRequest {
        var path = target
        var query: [String: String] = [:]
        if let components = URLComponents(string: "http://localhost" + target) {
            path = components.percentEncodedPath
            for item in components.queryItems ?? [] {
                query[item.name] = item.value ?? ""
            }
        } else if let index = target.firstIndex(of: "?") {
            path = String(target[..<index])
            let queryString = String(target[target.index(after: index)...])
            for pair in queryString.split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let key = URLPercentDecoder.decode(String(parts[0]))
                let value = parts.count > 1 ? URLPercentDecoder.decode(String(parts[1])) : ""
                query[key] = value
            }
        }
        let decoded = path.split(separator: "/", omittingEmptySubsequences: false)
            .map { URLPercentDecoder.decode(String($0)) }
            .joined(separator: "/")
        return HTTPRequest(method: method, rawPath: target, path: decoded, query: query, headers: headers, body: body)
    }
}

/// 百分号解码。先把 %XX 还原成字节，再依次尝试 UTF-8、GB18030，最后无损转换。
enum URLPercentDecoder {
    static func decode(_ string: String, plusAsSpace: Bool = false) -> String {
        guard string.contains("%") || (plusAsSpace && string.contains("+")) else { return string }
        var bytes: [UInt8] = []
        let scalars = Array(string.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "%" , index + 2 < scalars.count,
               let high = hexValue(scalars[index + 1]), let low = hexValue(scalars[index + 2]) {
                bytes.append(high << 4 | low)
                index += 3
                continue
            }
            if plusAsSpace && scalar == "+" {
                bytes.append(UInt8(ascii: " "))
                index += 1
                continue
            }
            for byte in String(scalar).utf8 { bytes.append(byte) }
            index += 1
        }
        let data = Data(bytes)
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gb18030)) { return gb }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func hexValue(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar {
        case "0"..."9": return UInt8(scalar.value - 48)
        case "a"..."f": return UInt8(scalar.value - 87)
        case "A"..."F": return UInt8(scalar.value - 55)
        default: return nil
        }
    }

    static func encodePath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
    }
}
