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

/// 录屏时点击圈的状态：还在的圈、补帧用的干净底图、圈淡完后要不要补一帧干净的收尾。只在录屏引擎的串行队列上用。
/// 圈是直接画在真实画面上的，所以那一帧不能再拿来当以后补帧的底图（不然旧圈会一直留在画面上），要另留一份干净的。
struct ClickRingCompositor {
    let scale: CGFloat
    private(set) var clicks: [ClickRingDrawer.Click] = []
    /// 最近一帧真实画面的干净版本：那一帧上画了圈时才有；没画圈时那一帧本身就是干净的。
    private var cleanCopy: CVPixelBuffer?
    /// 画过圈、还没补干净的收尾帧。
    private(set) var needsClose = false

    init(scale: CGFloat) {
        self.scale = scale
    }

    /// 没有圈要画、也不用收尾：补帧计时器可以停了。
    var isIdle: Bool { clicks.isEmpty && !needsClose }

    mutating func add(_ point: CGPoint, at time: Double) {
        clicks.append(ClickRingDrawer.Click(point: point, time: time))
    }

    /// 真实画面来了：有圈就先留一份干净的，再在这一帧上画圈（原地改）；没有圈时这一帧就是干净底图。
    mutating func decorate(realFrame pixels: CVPixelBuffer, at time: Double) {
        expire(at: time)
        guard !clicks.isEmpty else {
            cleanCopy = nil
            return
        }
        cleanCopy = ClickRingDrawer.copy(pixels)
        if ClickRingDrawer.draw(clicks, at: time, scale: scale, on: pixels) > 0 { needsClose = true }
    }

    /// 补帧：在干净底图上画上还在的圈；圈都淡完了就补一帧干净的收尾。lastFrame 是最近一帧真实画面。
    /// 返回要写进视频的帧，nil 表示这次不用补。
    mutating func fill(at time: Double, lastFrame: CVPixelBuffer?) -> CVPixelBuffer? {
        expire(at: time)
        guard let base = cleanBase(lastFrame: lastFrame) else { return nil }
        if clicks.isEmpty {
            guard needsClose else { return nil }
            needsClose = false
            return ClickRingDrawer.copy(base)
        }
        guard let frame = ClickRingDrawer.copy(base) else { return nil }
        if ClickRingDrawer.draw(clicks, at: time, scale: scale, on: frame) > 0 { needsClose = true }
        return frame
    }

    /// 干净的底图（停止时补最后一帧也用它）。
    func cleanBase(lastFrame: CVPixelBuffer?) -> CVPixelBuffer? { cleanCopy ?? lastFrame }

    private mutating func expire(at time: Double) {
        clicks.removeAll { time - $0.time >= ClickRing.duration }
    }
}
