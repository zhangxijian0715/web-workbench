// 生成 App 图标：蓝色渐变圆角方块，白色地球，右下角为白色文件图标。
// 用法：swift Scripts/make-icon.swift Resources/AppIcon.icns
import Foundation
import CoreGraphics
import ImageIO

let size = 1024
let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

func render(_ pixel: Int) -> CGImage? {
    let scale = CGFloat(pixel) / CGFloat(size)
    let context = CGContext(data: nil, width: pixel, height: pixel, bitsPerComponent: 8, bytesPerRow: pixel * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: scale, y: scale)

    // 背景
    let bounds = CGRect(x: 0, y: 0, width: size, height: size)
    let radius: CGFloat = 228
    let path = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    context.addPath(path)
    context.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [color(0x65a9f6), color(0x4c95eb), color(0x3481e0)] as CFArray,
                              locations: [0, 0.5, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(size)), end: CGPoint(x: 0, y: 0), options: [])

    // 地球
    let center = CGPoint(x: 430, y: 520)
    let radiusGlobe: CGFloat = 272
    context.setStrokeColor(color(0xffffff))
    context.setLineWidth(44)
    context.setLineCap(.round)
    context.strokeEllipse(in: CGRect(x: center.x - radiusGlobe, y: center.y - radiusGlobe, width: radiusGlobe * 2, height: radiusGlobe * 2))
    context.move(to: CGPoint(x: center.x - radiusGlobe, y: center.y))
    context.addLine(to: CGPoint(x: center.x + radiusGlobe, y: center.y))
    context.strokePath()
    context.strokeEllipse(in: CGRect(x: center.x - radiusGlobe * 0.5, y: center.y - radiusGlobe, width: radiusGlobe, height: radiusGlobe * 2))

    // 右下角文件图标
    let docWidth: CGFloat = 290
    let docHeight: CGFloat = 340
    let docX: CGFloat = 585
    let docY: CGFloat = 205
    let fold: CGFloat = 66
    let doc = CGMutablePath()
    doc.move(to: CGPoint(x: docX, y: docY))
    doc.addLine(to: CGPoint(x: docX, y: docY + docHeight - 24))
    doc.addArc(tangent1End: CGPoint(x: docX + 24, y: docY + docHeight), tangent2End: CGPoint(x: docX + docWidth - fold, y: docY + docHeight), radius: 24)
    doc.addLine(to: CGPoint(x: docX + docWidth - fold, y: docY + docHeight))
    doc.addLine(to: CGPoint(x: docX + docWidth, y: docY + docHeight - fold))
    doc.addLine(to: CGPoint(x: docX + docWidth, y: docY + 24))
    doc.addArc(tangent1End: CGPoint(x: docX + docWidth - 24, y: docY), tangent2End: CGPoint(x: docX + 24, y: docY), radius: 24)
    doc.closeSubpath()

    // 简洁的白色线描文件：先用同色渐变填充遮挡地球线条，再描白边。
    context.saveGState()
    context.addPath(doc)
    context.clip()
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(size)), end: CGPoint(x: 0, y: 0), options: [])
    context.restoreGState()

    context.setStrokeColor(color(0xffffff))
    context.setLineWidth(22)
    context.setLineJoin(.round)
    context.setLineCap(.round)
    context.addPath(doc)
    context.strokePath()

    context.move(to: CGPoint(x: docX + docWidth - fold, y: docY + docHeight))
    context.addLine(to: CGPoint(x: docX + docWidth - fold, y: docY + docHeight - fold))
    context.addLine(to: CGPoint(x: docX + docWidth, y: docY + docHeight - fold))
    context.strokePath()

    return context.makeImage()
}

func writePNG(_ image: CGImage, to url: URL) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
}

let iconsetURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset", isDirectory: true)
try? FileManager.default.removeItem(at: iconsetURL)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]
for (name, pixel) in specs {
    if let image = render(pixel) {
        writePNG(image, to: iconsetURL.appendingPathComponent(name))
    }
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", outputPath]
try process.run()
process.waitUntilExit()
print(process.terminationStatus == 0 ? "已生成 \(outputPath)" : "生成失败")
