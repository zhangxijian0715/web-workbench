import CoreServices
import Foundation

/// 把本程序注册为 HTML 文件的默认打开方式，供安装脚本调用。
enum HTMLHandler {
    static func setDefault() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        return LSSetDefaultRoleHandlerForContentType("public.html" as CFString, LSRolesMask.all, bundleID as CFString) == noErr
    }
}
