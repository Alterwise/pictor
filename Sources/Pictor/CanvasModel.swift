import AppKit
import CoreImage
import PictorCore

/// 一张正在标注的图：底图（像素）、每点几像素、标注文档，以及马赛克、模糊用的处理过的底图（第一次用时才算）。
@MainActor
final class CanvasModel {
    let baseImage: CGImage
    let scale: CGFloat
    var document: AnnotationDocument
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    init(baseImage: CGImage, scale: CGFloat, document: AnnotationDocument? = nil) {
        self.baseImage = baseImage
        self.scale = scale
        self.document = document ?? AnnotationDocument(canvasSize: CGSize(width: CGFloat(baseImage.width) / scale,
                                                                          height: CGFloat(baseImage.height) / scale))
    }

    /// 底图里当前画布（裁剪后）那一块的像素范围。
    var cropPixelRect: CGRect {
        let origin = document.cropOrigin, size = document.canvasSize
        return SelectionGeometry.pixelRect(CGRect(origin: origin, size: size), scale: scale)
            .intersection(CGRect(x: 0, y: 0, width: baseImage.width, height: baseImage.height))
    }

    /// 整张底图打成马赛克。算不出来是 nil，画的时候涂灰（见 AnnotationRenderer.drawEffect），不拿原图顶替。
    private(set) lazy var pixelated: CGImage? = {
        let input = CIImage(cgImage: baseImage)
        let filter = CIFilter(name: "CIPixellate", parameters: [
            kCIInputImageKey: input.clampedToExtent(), kCIInputScaleKey: max(8, 9 * scale),
            kCIInputCenterKey: CIVector(x: 0, y: 0),
        ])
        return filter?.outputImage.flatMap { Self.ciContext.createCGImage($0.cropped(to: input.extent), from: input.extent) }
    }()

    /// 整张底图模糊。算不出来同样是 nil。
    private(set) lazy var blurred: CGImage? = {
        let input = CIImage(cgImage: baseImage)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: Double(7 * scale)).cropped(to: input.extent)
        return Self.ciContext.createCGImage(output, from: input.extent)
    }()
}
