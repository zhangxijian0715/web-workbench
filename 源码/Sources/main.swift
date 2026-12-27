import AppKit
import Foundation

if CommandLine.arguments.contains("--set-html-handler") {
    exit(HTMLHandler.setDefault() ? 0 : 1)
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.run()
