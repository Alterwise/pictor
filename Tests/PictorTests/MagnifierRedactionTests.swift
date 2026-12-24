import CoreGraphics
import Foundation
import PictorCore
import Testing
@testable import Pictor

/// 放大镜不能露出已经遮住的内容：逐个像素比。
/// 底图每个像素非黑即白（看不出规律的花纹，当作要遮的字），所以「露出原文」就是和原图的像素一样。
@MainActor
struct MagnifierRedactionTests {
    // 画布 200×200 点、每点 2 像素。放大镜取 (20,20) 起 40×40 点，放大 2 倍画在右下角，圆半径 40 点，不碰取景那块。
    nonisolated static let scale: CGFloat = 2
    nonisolated static let source = CGRect(x: 20, y: 20, width: 40, height: 40)
    nonisolated static let center = CGPoint(x: 140, y: 140)
    nonisolated static let lens = AnnotationShape.magnifier(source: source, center: center, zoom: 2)
    nonisolated static let plain = AnnotationStyle(color: .red, lineWidth: 3, fontSize: 16)
    nonisolated static let filled = AnnotationStyle(color: .black, lineWidth: 3, fontSize: 16, filled: true)

    struct Cover: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let shape: AnnotationShape
        let style: AnnotationStyle
    }

    /// 六种遮挡，都把取景那块全盖住。
    nonisolated static let covers: [Cover] = [
        Cover(testDescription: "矩形马赛克", shape: .mosaic(CGRect(x: 10, y: 10, width: 60, height: 60)), style: plain),
        Cover(testDescription: "矩形模糊", shape: .blur(CGRect(x: 10, y: 10, width: 60, height: 60)), style: plain),
        Cover(testDescription: "马赛克画笔", shape: .mosaicBrush([CGPoint(x: 15, y: 40), CGPoint(x: 65, y: 40)], width: 60), style: plain),
        Cover(testDescription: "模糊画笔", shape: .blurBrush([CGPoint(x: 15, y: 40), CGPoint(x: 65, y: 40)], width: 60), style: plain),
        Cover(testDescription: "填充的矩形", shape: .rectangle(CGRect(x: 10, y: 10, width: 60, height: 60)), style: filled),
        Cover(testDescription: "填充的椭圆", shape: .ellipse(CGRect(x: 5, y: 5, width: 70, height: 70)), style: filled),
    ]

    // MARK: - 遮住的看不到

    @Test(arguments: covers) func coverBelowTheMagnifierStaysHidden(_ cover: Cover) {
        let model = Self.model()
        model.document.add(cover.shape, style: cover.style)
        model.document.add(Self.lens, style: Self.plain)
        Self.expectHidden(model)
    }

    @Test(arguments: covers) func coverAddedAfterTheMagnifierStaysHidden(_ cover: Cover) {
        let model = Self.model()
        model.document.add(Self.lens, style: Self.plain)
        model.document.add(cover.shape, style: cover.style)
        Self.expectHidden(model)
    }

    @Test func undoAndRedoFollowTheCover() {
        let model = Self.model()
        model.document.add(Self.lens, style: Self.plain)
        model.document.add(Self.covers[0].shape, style: Self.plain)
        Self.expectHidden(model)
        model.document.undo()
        Self.expectUntouched(model)
        model.document.redo()
        Self.expectHidden(model)
    }

    @Test func movingAndResizingTheCoverIsFollowed() {
        let model = Self.model()
        let cover = model.document.add(.mosaic(CGRect(x: 10, y: 100, width: 60, height: 60)), style: Self.plain)
        model.document.add(Self.lens, style: Self.plain)
        Self.expectUntouched(model)
        model.document.move(cover, by: CGVector(dx: 0, dy: -90))
        Self.expectHidden(model)
        // 缩小到只剩左半边。
        model.document.update(cover, shape: .mosaic(CGRect(x: 10, y: 10, width: 30, height: 60)))
        Self.expectLeftHalfHidden(model)
    }

    @Test func movingTheMagnifierOntoACoverHidesIt() {
        let model = Self.model()
        model.document.add(Self.covers[0].shape, style: Self.plain)
        let id = model.document.add(.magnifier(source: Self.source.offsetBy(dx: 0, dy: 100), center: Self.center, zoom: 2), style: Self.plain)
        model.document.update(id, shape: Self.lens)
        Self.expectHidden(model)
    }

    @Test func croppingKeepsTheCover() {
        let model = Self.model()
        model.document.add(Self.lens, style: Self.plain)
        model.document.add(Self.covers[0].shape, style: Self.plain)
        model.document.crop(to: CGRect(x: 15, y: 15, width: 180, height: 180))
        Self.expectHidden(model, shift: 15)
        // 打了码的那块整个裁到画布外面，放大镜里也还是码。
        let away = Self.model()
        away.document.add(Self.lens, style: Self.plain)
        away.document.add(Self.covers[0].shape, style: Self.plain)
        let hidden = Self.lensPixels(away)
        away.document.crop(to: CGRect(x: 90, y: 90, width: 100, height: 100))
        #expect(Self.difference(Self.lensPixels(away, shift: 90), hidden) <= 2)
    }

    @Test func missingEffectIsPaintedGrayInsteadOfShowingTheOriginal() {
        let model = Self.model()
        let ctx = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        AnnotationRenderer.drawBase(model, in: ctx)
        AnnotationRenderer.drawEffect(nil, pixels: model.cropPixelRect, model: model, ctx: ctx)
        #expect(Set(Self.red(ctx.makeImage()!).pixels).count == 1)
    }

    // MARK: - 没遮住的和以前一样

    @Test func uncoveredContentIsMagnifiedPixelForPixel() {
        let model = Self.model()
        model.document.add(Self.lens, style: Self.plain)
        Self.expectUntouched(model)
    }

    @Test(arguments: covers) func halfCoveredShowsTheCoverOnlyWhereItIs(_ cover: Cover) {
        let model = Self.model()
        // 挪到左边，只盖住取景那块的一部分（画笔两头是圆的，多挪一点），最右盖到 50 点，也就是第 100 个像素。
        var isBrush = false
        switch cover.shape {
        case .mosaicBrush, .blurBrush: isBrush = true
        default: break
        }
        model.document.add(cover.shape.offsetBy(dx: isBrush ? -45 : -30, dy: 0), style: cover.style)
        model.document.add(Self.lens, style: Self.plain)
        Self.expectMatchesCanvas(model)
        let seen = Self.lensPixels(model), original = Self.originalPixels()
        let right = Self.lensPoints.indices.filter { Self.lensPoints[$0].sourceX >= 101 }
        let left = Self.lensPoints.indices.filter { Self.lensPoints[$0].sourceX < 56 && abs(Self.lensPoints[$0].sourceY - 80) < 10 }
        #expect(!right.isEmpty && !left.isEmpty)
        #expect(right.allSatisfy { seen[$0] == original[$0] }, "没盖住的一边要和原图一模一样")
        #expect(Self.sameShare(left.map { seen[$0] }, left.map { original[$0] }) < 0.6, "盖住的一边不能是原图")
    }

    @Test func otherAnnotationsAreNotMagnified() {
        let model = Self.model()
        model.document.add(.rectangle(CGRect(x: 25, y: 25, width: 30, height: 30)), style: Self.plain)
        model.document.add(.ellipse(CGRect(x: 25, y: 25, width: 30, height: 30)), style: Self.plain)
        model.document.add(Self.lens, style: Self.plain)
        model.document.add(.arrow(from: CGPoint(x: 25, y: 25), to: CGPoint(x: 55, y: 55)), style: Self.plain)
        Self.expectUntouched(model)
    }

    // MARK: - 编辑时看到的和导出的一样

    @Test func draggingACoverUpdatesTheMagnifierLive() {
        let model = Self.model()
        model.document.add(Self.lens, style: Self.plain)
        model.document.add(.mosaic(CGRect(x: 10, y: 100, width: 60, height: 60)), style: Self.plain)
        let controller = CanvasController(model: model, settings: Self.settings())
        #expect(controller.mouseDown(at: CGPoint(x: 40, y: 130), clickCount: 1, shift: false))
        controller.mouseDragged(to: CGPoint(x: 40, y: 40), shift: false)
        let live = Self.lensPixels(Self.onScreen(controller))
        controller.mouseUp(at: CGPoint(x: 40, y: 40), shift: false)
        #expect(live == Self.lensPixels(model))
        Self.expectHidden(model)
    }

    @Test func drawingANewCoverUpdatesTheMagnifierLive() {
        let model = Self.model()
        model.document.add(Self.lens, style: Self.plain)
        let controller = CanvasController(model: model, settings: Self.settings())
        controller.tool = .mosaic
        #expect(controller.mouseDown(at: CGPoint(x: 10, y: 10), clickCount: 1, shift: false))
        controller.mouseDragged(to: CGPoint(x: 70, y: 70), shift: false)
        let live = Self.lensPixels(Self.onScreen(controller))
        controller.mouseUp(at: CGPoint(x: 70, y: 70), shift: false)
        #expect(live == Self.lensPixels(model))
        Self.expectHidden(model)
    }

    @Test func drawingANewMagnifierOverACoverNeverShowsTheOriginal() {
        let model = Self.model()
        model.document.add(Self.covers[0].shape, style: Self.plain)
        let controller = CanvasController(model: model, settings: Self.settings())
        controller.tool = .magnifier
        #expect(controller.mouseDown(at: CGPoint(x: 20, y: 20), clickCount: 1, shift: false))
        controller.mouseDragged(to: CGPoint(x: 60, y: 60), shift: false)
        let live = Self.onScreen(controller)
        controller.mouseUp(at: CGPoint(x: 60, y: 60), shift: false)
        // 刚画出来的放大镜就盖在取景的地方，圆心 (40, 40)。
        #expect(Self.lensPixels(live, center: CGPoint(x: 40, y: 40)) == Self.lensPixels(model, center: CGPoint(x: 40, y: 40)))
        #expect(Self.sameShare(Self.lensPixels(live, center: CGPoint(x: 40, y: 40)), Self.originalPixels()) < 0.6)
    }

    // MARK: - 比像素

    /// 放大镜圆里的一个导出像素，和它对应的底图像素。
    struct LensPoint { let dx: Int, dy: Int, sourceX: Int, sourceY: Int }

    /// 圆半径 80 像素，边上有 3 点宽的白圈，只取里面的。放大 2 倍，每个底图像素正好对应 2×2。
    static let lensPoints: [LensPoint] = {
        var points: [LensPoint] = []
        for y in 0..<160 {
            for x in 0..<160 where hypot(Double(x) - 79.5, Double(y) - 79.5) < 74 {
                points.append(LensPoint(dx: x - 80, dy: y - 80, sourceX: 40 + x / 2, sourceY: 40 + y / 2))
            }
        }
        return points
    }()

    static func secret(_ x: Int, _ y: Int) -> UInt8 {
        var h = UInt32(truncatingIfNeeded: x &* 73_856_093 ^ y &* 19_349_663)
        h ^= h >> 13
        h = h &* 1_274_126_177
        return (h >> 16) & 1 == 0 ? 0 : 255
    }

    static func model() -> CanvasModel {
        let side = 400
        var data = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let i = (y * side + x) * 4
                data[i] = secret(x, y); data[i + 1] = data[i]; data[i + 2] = data[i]
            }
        }
        let ctx = CGContext(data: &data, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return CanvasModel(baseImage: ctx.makeImage()!, scale: scale)
    }

    static func settings() -> AppSettings {
        AppSettings(defaults: UserDefaults(suiteName: "pictor.tests.\(UUID().uuidString)")!)
    }

    /// 红色通道，左上原点一行行排。
    static func red(_ image: CGImage) -> (pixels: [UInt8], width: Int) {
        let width = image.width, height = image.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (stride(from: 0, to: data.count, by: 4).map { data[$0] }, width)
    }

    /// 编辑时屏幕上画的样子（底图、标注、正在拖的那个），按同样的倍数画成图。
    static func onScreen(_ controller: CanvasController) -> CGImage {
        let size = controller.model.document.canvasSize, scale = controller.model.scale
        let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: size.height * scale)
        ctx.scaleBy(x: scale, y: -scale)
        AnnotationRenderer.drawBase(controller.model, in: ctx)
        controller.draw(in: ctx)
        return ctx.makeImage()!
    }

    static func lensPixels(_ image: CGImage, center: CGPoint = center) -> [UInt8] {
        let (pixels, width) = red(image)
        let cx = Int(center.x * scale), cy = Int(center.y * scale)
        return lensPoints.map { pixels[(cy + $0.dy) * width + cx + $0.dx] }
    }

    /// 导出后放大镜里的像素。shift：裁剪后放大镜往左上挪了多少点。
    static func lensPixels(_ model: CanvasModel, center: CGPoint = center, shift: CGFloat = 0) -> [UInt8] {
        lensPixels(CanvasExporter.image(of: model, includeMeasure: false)!, center: CGPoint(x: center.x - shift, y: center.y - shift))
    }

    static func originalPixels() -> [UInt8] { lensPoints.map { secret($0.sourceX, $0.sourceY) } }

    /// 画布上取景那块现在的样子（放大镜不盖着它，直接从导出的图里读）。
    static func canvasPixels(_ model: CanvasModel, shift: CGFloat = 0) -> [UInt8] {
        let (pixels, width) = red(CanvasExporter.image(of: model, includeMeasure: false)!)
        let offset = Int(shift * scale)
        return lensPoints.map { pixel in
            let x = pixel.sourceX - offset, y = pixel.sourceY - offset
            return pixels[y * width + x]
        }
    }

    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0 }

    /// 有多少像素和原文一样（黑白各半的花纹，全遮成一个颜色时大约一半碰巧一样）。
    static func sameShare(_ a: [UInt8], _ b: [UInt8]) -> Double {
        Double(zip(a, b).filter { abs(Int($0) - Int($1)) <= 8 }.count) / Double(max(1, a.count))
    }

    static func expectMatchesCanvas(_ model: CanvasModel, shift: CGFloat = 0, _ location: SourceLocation = #_sourceLocation) {
        #expect(difference(lensPixels(model, shift: shift), canvasPixels(model, shift: shift)) <= 2,
                "放大镜里要和画布上看到的一样", sourceLocation: location)
    }

    static func expectHidden(_ model: CanvasModel, shift: CGFloat = 0, _ location: SourceLocation = #_sourceLocation) {
        #expect(sameShare(lensPixels(model, shift: shift), originalPixels()) < 0.6, "放大镜里露出了原文", sourceLocation: location)
        expectMatchesCanvas(model, shift: shift, location)
    }

    static func expectUntouched(_ model: CanvasModel, _ location: SourceLocation = #_sourceLocation) {
        #expect(lensPixels(model) == originalPixels(), "没遮住时要和原图一模一样", sourceLocation: location)
    }

    static func expectLeftHalfHidden(_ model: CanvasModel, _ location: SourceLocation = #_sourceLocation) {
        let seen = lensPixels(model), original = originalPixels()
        let left = lensPoints.indices.filter { lensPoints[$0].sourceX < 80 }, right = lensPoints.indices.filter { lensPoints[$0].sourceX >= 80 }
        #expect(sameShare(left.map { seen[$0] }, left.map { original[$0] }) < 0.6, "盖住的一半露出了原文", sourceLocation: location)
        #expect(right.allSatisfy { seen[$0] == original[$0] }, "没盖住的一半要和原图一模一样", sourceLocation: location)
        expectMatchesCanvas(model, location)
    }
}
