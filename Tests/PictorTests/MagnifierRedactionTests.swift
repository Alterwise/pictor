import AppKit
import Foundation
import PictorCore
import Testing
@testable import Pictor

/// 放大镜里看到的要和画布上那块看到的一样，遮住的内容不能露出来：逐个像素比。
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
    }

    @Test func croppedAwayContentIsBlank() {
        // 取景那块从中间裁开：裁掉的左半边留白，剩下的右半边位置、大小都不变。
        let half = Self.model()
        half.document.add(Self.lens, style: Self.plain)
        half.document.crop(to: CGRect(x: 40, y: 0, width: 160, height: 200))
        let image = CanvasExporter.image(of: half, includeMeasure: false)!
        let seen = Self.lensPixels(image, center: CGPoint(x: 100, y: 140)), original = Self.originalPixels()
        for (k, point) in Self.lensPoints.enumerated() where point.sourceX < 80 ? seen[k] != 255 : seen[k] != original[k] {
            Issue.record("裁掉的没留白，或者剩下的变了：\(point)")
            break
        }
        // 整块裁掉就全白。
        let away = Self.model()
        away.document.add(Self.lens, style: Self.plain)
        away.document.crop(to: CGRect(x: 90, y: 90, width: 100, height: 100))
        #expect(Set(Self.lensPixels(away, shift: 90)) == [255])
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

    // MARK: - 画笔、箭头这些和画布上一样

    /// 都画在取景那块里，不碰右下角的放大镜。
    nonisolated static let marks: [Cover] = [
        Cover(testDescription: "画笔", shape: .pen([CGPoint(x: 22, y: 30), CGPoint(x: 50, y: 45), CGPoint(x: 30, y: 55)]), style: ink),
        Cover(testDescription: "荧光笔", shape: .highlighter([CGPoint(x: 22, y: 40), CGPoint(x: 58, y: 40)]), style: ink),
        Cover(testDescription: "直线", shape: .line(from: CGPoint(x: 22, y: 25), to: CGPoint(x: 58, y: 50)), style: ink),
        Cover(testDescription: "箭头", shape: .arrow(from: CGPoint(x: 25, y: 25), to: CGPoint(x: 55, y: 55)), style: ink),
        Cover(testDescription: "方框", shape: .rectangle(CGRect(x: 28, y: 28, width: 24, height: 24)), style: ink),
        Cover(testDescription: "椭圆", shape: .ellipse(CGRect(x: 28, y: 28, width: 24, height: 24)), style: ink),
        Cover(testDescription: "文字", shape: .text(origin: CGPoint(x: 24, y: 30), string: "Abc", size: CGSize(width: 40, height: 20)), style: ink),
        Cover(testDescription: "序号", shape: .counter(center: CGPoint(x: 40, y: 40), number: 1), style: ink),
    ]
    nonisolated static let ink = AnnotationStyle(color: .blue, lineWidth: 6, fontSize: 16)

    @Test(arguments: marks) func marksOnTheSourceLookTheSameInTheMagnifier(_ mark: Cover) {
        for markFirst in [true, false] {
            let model = Self.model()
            if markFirst { model.document.add(mark.shape, style: mark.style) }
            model.document.add(Self.lens, style: Self.plain)
            if !markFirst { model.document.add(mark.shape, style: mark.style) }
            Self.expectMatchesCanvas(model)
            #expect(Self.lensPixels(model) != Self.originalPixels(), "画在取景范围里的要一起放大")
        }
    }

    @Test func penHidingHalfOfTheTextStaysHidden() {
        for penFirst in [true, false] {
            let model = Self.model()
            // 竖着一笔，盖住左半边。
            let pen = AnnotationShape.pen([CGPoint(x: 20, y: 10), CGPoint(x: 20, y: 80)])
            let style = AnnotationStyle(color: .black, lineWidth: 40, fontSize: 16)
            if penFirst { model.document.add(pen, style: style) }
            model.document.add(Self.lens, style: Self.plain)
            if !penFirst { model.document.add(pen, style: style) }
            Self.expectLeftHalfHidden(model)
            model.document.undo()
            model.document.redo()
            Self.expectLeftHalfHidden(model)
        }
    }

    @Test func highlighterTintsWithoutHiding() {
        let model = Self.model()
        model.document.add(.highlighter([CGPoint(x: 0, y: 40), CGPoint(x: 80, y: 40)]), style: AnnotationStyle(color: .blue, lineWidth: 60, fontSize: 16))
        model.document.add(Self.lens, style: Self.plain)
        Self.expectMatchesCanvas(model)
        for (seen, original) in zip(Self.lensPixels(model), Self.originalPixels()) where original == 0 ? seen != 0 : !(120...160).contains(seen) {
            Issue.record("黑字应该还是黑的，白底应该染上颜色：原来 \(original)，现在 \(seen)")
            break
        }
    }

    @Test func orderIsTheSameAsOnTheCanvas() {
        // 画笔上面再盖马赛克、马赛克上面再写字，叠起来要和画布上一样。
        let model = Self.model()
        model.document.add(.pen([CGPoint(x: 22, y: 30), CGPoint(x: 58, y: 30)]), style: Self.ink)
        model.document.add(.mosaic(CGRect(x: 15, y: 15, width: 30, height: 50)), style: Self.plain)
        model.document.add(Self.lens, style: Self.plain)
        model.document.add(.arrow(from: CGPoint(x: 25, y: 50), to: CGPoint(x: 55, y: 50)), style: Self.ink)
        Self.expectMatchesCanvas(model)
    }

    @Test func marksOnTopOfTheMagnifierAreNotMagnifiedAgain() {
        // 刚画出来的放大镜盖在取景的地方，在上面画圈是圈放大后的字，圈不能在放大镜里再出现一个更大的。
        let center = CGPoint(x: 40, y: 40), ring = AnnotationShape.ellipse(CGRect(x: 25, y: 25, width: 30, height: 30))
        let model = Self.model()
        model.document.add(.magnifier(source: Self.source, center: center, zoom: 2), style: Self.plain)
        let before = Self.lensPixels(model, center: center)
        model.document.add(ring, style: Self.ink)
        let after = Self.lensPixels(model, center: center)
        // 圈的半径 30 像素、线宽 12 像素；离圈远一点的地方都不该变。
        let changed = Self.lensPoints.indices.filter { k in
            let distance = hypot(Double(Self.lensPoints[k].dx) + 0.5, Double(Self.lensPoints[k].dy) + 0.5)
            return abs(distance - 30) > 8 && before[k] != after[k]
        }
        #expect(changed.isEmpty, "圈以外的地方变了 \(changed.count) 个像素")
        #expect(before != after)
    }

    @Test func spotlightMeasureAndOtherMagnifiersAreNotMagnified() {
        let model = Self.model()
        model.document.add(.magnifier(source: Self.source, center: CGPoint(x: 40, y: 40), zoom: 1.2), style: Self.plain)
        model.document.add(.measureLine(from: CGPoint(x: 22, y: 40), to: CGPoint(x: 58, y: 40)), style: Self.ink)
        model.document.add(.measureRect(CGRect(x: 25, y: 25, width: 30, height: 30)), style: Self.ink)
        model.document.add(.spotlight(CGRect(x: 0, y: 150, width: 20, height: 20)), style: Self.ink)
        model.document.add(Self.lens, style: Self.plain)
        #expect(Self.lensPixels(CanvasExporter.image(of: model, includeMeasure: true)!) == Self.originalPixels())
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

    @Test func drawingWithThePenUpdatesTheMagnifierLive() {
        let model = Self.model()
        model.document.add(Self.lens, style: Self.plain)
        let controller = CanvasController(model: model, settings: Self.settings())
        controller.tool = .pen
        #expect(controller.mouseDown(at: CGPoint(x: 22, y: 30), clickCount: 1, shift: false))
        controller.mouseDragged(to: CGPoint(x: 58, y: 50), shift: false)
        let live = Self.lensPixels(Self.onScreen(controller))
        controller.mouseUp(at: CGPoint(x: 58, y: 50), shift: false)
        #expect(live != Self.originalPixels())
        #expect(live == Self.lensPixels(model))
        // 拖走这一笔，放大镜里跟着没了。
        controller.tool = nil
        #expect(controller.mouseDown(at: CGPoint(x: 40, y: 40), clickCount: 1, shift: false))
        controller.mouseDragged(to: CGPoint(x: 40, y: 120), shift: false)
        #expect(Self.lensPixels(Self.onScreen(controller)) == Self.originalPixels())
    }

    @Test func textBeingEditedIsHiddenInBothPlaces() {
        let model = Self.model()
        let id = model.document.add(.text(origin: CGPoint(x: 24, y: 30), string: "Abc", size: CGSize(width: 40, height: 20)), style: Self.ink)
        model.document.add(Self.lens, style: Self.plain)
        let controller = CanvasController(model: model, settings: Self.settings())
        controller.hiddenWhileEditing = id
        #expect(Self.lensPixels(Self.onScreen(controller)) == Self.originalPixels())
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
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        AnnotationRenderer.drawBase(controller.model, in: ctx)
        controller.draw(in: ctx)
        NSGraphicsContext.current = previous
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
