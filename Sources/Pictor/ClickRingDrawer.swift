import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import PictorCore

/// 把点击高亮圈画进录屏的视频帧（BGRA 像素缓冲）。不靠屏幕上的浮窗，只要录进视频就一定有圈。
enum ClickRingDrawer {
    /// 一次点击：位置（像素，左上原点）和点击时刻（视频时间，秒）。
    struct Click {
        let point: CGPoint
        let time: Double
    }

    /// 在 time 时刻把还没淡完的圈画到 buffer 上（原地修改）。返回画了几个。
    @discardableResult
    static func draw(_ clicks: [Click], at time: Double, scale: CGFloat, on buffer: CVPixelBuffer) -> Int {
        let rings = clicks.compactMap { click -> (CGPoint, CGFloat, CGFloat)? in
            guard let look = ClickRing.appearance(elapsed: time - click.time, scale: scale) else { return nil }
            return (click.point, look.radius, look.alpha)
        }
        guard !rings.isEmpty else { return 0 }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let ctx = CGContext(data: base, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return 0 }
        let height = CGFloat(CVPixelBufferGetHeight(buffer))
        for (point, radius, alpha) in rings {
            // CGContext 原点在左下，点击位置是左上原点。
            let rect = CGRect(x: point.x - radius, y: height - point.y - radius, width: radius * 2, height: radius * 2)
            ctx.setFillColor(CGColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 0.35 * alpha))
            ctx.fillEllipse(in: rect)
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 0.8, blue: 0, alpha: alpha))
            ctx.setLineWidth(3 * scale)
            ctx.strokeEllipse(in: rect)
        }
        return rings.count
    }

    /// 拷一份像素缓冲（补帧用：在干净的上一帧上画圈）。
    static func copy(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source)
        var target: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, CVPixelBufferGetPixelFormatType(source), attributes, &target) == kCVReturnSuccess,
              let target else { return nil }
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(target, [])
        defer {
            CVPixelBufferUnlockBaseAddress(target, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let from = CVPixelBufferGetBaseAddress(source), let to = CVPixelBufferGetBaseAddress(target) else { return nil }
        let fromRow = CVPixelBufferGetBytesPerRow(source), toRow = CVPixelBufferGetBytesPerRow(target)
        let bytes = min(fromRow, toRow)
        for y in 0..<height {
            memcpy(to.advanced(by: y * toRow), from.advanced(by: y * fromRow), bytes)
        }
        return target
    }

    /// 用像素缓冲做一个视频采样，时间是 seconds。
    static func sampleBuffer(_ buffer: CVPixelBuffer, at seconds: Double) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 1_000_000_000),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        return sample
    }
}
