import AppKit
import ImageIO
import PictorCore
import UniformTypeIdentifiers

/// 把图存成文件、放进剪贴板。
@MainActor
enum ImageOutput {
    enum OutputError: Error { case encodeFailed }

    /// 存到文件夹里，文件名自动起，返回文件位置。
    static func save(_ image: CGImage, to folder: URL, format: ImageFormat, jpegQuality: Double) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        let name = FileNamer.name(for: Date(), extension: format.fileExtension, existing: existing)
        let url = folder.appendingPathComponent(name)
        try write(image, to: url, format: format, jpegQuality: jpegQuality)
        return url
    }

    static func write(_ image: CGImage, to url: URL, format: ImageFormat, jpegQuality: Double) throws {
        let type: UTType = format == .png ? .png : format == .jpg ? .jpeg : .heic
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw OutputError.encodeFailed
        }
        // JPG 没有透明，透明的地方（窗口阴影外）铺白底。
        let output = format == .jpg ? flattened(image) ?? image : image
        var options: [CFString: Any] = [:]
        if format != .png { options[kCGImageDestinationLossyCompressionQuality] = jpegQuality }
        CGImageDestinationAddImage(destination, output, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw OutputError.encodeFailed }
    }

    static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// 放进剪贴板：PNG 和 TIFF 各一份，聊天软件、文档、图片软件都能粘。
    static func copy(_ image: CGImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        if let png = pngData(image) { item.setData(png, forType: .png) }
        let rep = NSBitmapImageRep(cgImage: image)
        if let tiff = rep.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        pasteboard.writeObjects([item])
    }

    private static func flattened(_ image: CGImage) -> CGImage? {
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    /// 快门声（设置里打开才放）。
    static func playShutter() {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        if FileManager.default.fileExists(atPath: path) {
            NSSound(contentsOfFile: path, byReference: true)?.play()
        } else {
            NSSound(named: "Pop")?.play()
        }
    }
}
