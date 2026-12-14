import AppKit
import PictorCore
import SwiftUI

/// 长截图面板里预览要显示的东西。
struct ScrollPreviewFrame {
    /// 缩小过的长图。
    var image: CGImage
    /// 长图原本多大（像素）。
    var imageSize: CGSize
    /// 采集的屏幕每点几像素（预览里不放大到超过实际大小）。
    var pixelsPerPoint: CGFloat
    /// 最近一次新接上的那段在长图里的行。
    var latest: Range<Int>?
    /// 到这一张为止一共接上过几次新内容（变了就说明有新内容）。
    var appendCount: Int
}

/// 预览区：整张长图按宽度缩小显示，图越长缩得越小；缩到 minWidth 后宽度不变，在里面跟着最新接上的内容往下滚。
/// 用户往上翻看时不跟，再接上新内容或翻回最底下时又跟（见 ScrollPreviewLayout、ScrollPreviewFollow）。
final class ScrollPreviewScrollView: NSScrollView {
    /// 缩到这么窄就不再缩：再窄就看不清了。
    static let minWidth: CGFloat = 100

    private let canvas = ScrollPreviewCanvas()
    private(set) var follow = ScrollPreviewFollow()
    private var frameShown: ScrollPreviewFrame?
    private var lastAppendCount = 0
    private var lastViewport: CGSize = .zero
    /// 自己改滚动位置时为真：这时的滚动不算用户在翻。
    private var adjusting = false
    /// 预览区大小变了（控制器按它决定缩略图要画多宽）。
    var onViewportChange: ((CGSize) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        scrollerStyle = .overlay
        horizontalScrollElasticity = .none
        documentView = canvas
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipScrolled),
                                               name: NSView.boundsDidChangeNotification, object: contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var viewport: CGSize { contentView.bounds.size }
    var offset: CGFloat { contentView.bounds.minY }

    var previewLayout: ScrollPreviewLayout {
        ScrollPreviewLayout(viewport: viewport, minWidth: Self.minWidth, maxScale: 1 / max(1, frameShown?.pixelsPerPoint ?? 2))
    }

    var maxOffset: CGFloat { previewLayout.maxOffset(forImage: frameShown?.imageSize ?? .zero) }
    /// 长图在预览里画在哪（文档坐标，原点在左上）。
    var imageRect: CGRect { canvas.imageRect }
    /// 最近一次高亮的位置（自测核对用）。
    var highlightFrame: CGRect { canvas.highlightFrame }

    func show(_ frame: ScrollPreviewFrame?) {
        let appended = (frame?.appendCount ?? 0) > lastAppendCount
        lastAppendCount = frame?.appendCount ?? 0
        frameShown = frame
        if appended { follow.contentAppended() }
        relayout(flashLatest: appended)
    }

    override func layout() {
        adjusting = true
        super.layout()
        adjusting = false
        if viewport != lastViewport {
            lastViewport = viewport
            onViewportChange?(viewport)
            relayout(flashLatest: false)
        }
    }

    private func relayout(flashLatest: Bool) {
        adjusting = true
        defer { adjusting = false }
        let size = frameShown?.imageSize ?? .zero
        let layout = previewLayout
        let display = layout.displaySize(forImage: size)
        canvas.frame = CGRect(x: 0, y: 0, width: viewport.width, height: max(display.height, viewport.height))
        canvas.image = frameShown?.image
        canvas.imageRect = CGRect(x: ((viewport.width - display.width) / 2).rounded(), y: 0, width: display.width, height: display.height)
        canvas.needsDisplay = true
        let y = follow.offset(current: offset, maxOffset: layout.maxOffset(forImage: size))
        contentView.scroll(to: NSPoint(x: 0, y: y))
        reflectScrolledClipView(contentView)
        if flashLatest, let latest = frameShown?.latest {
            let scale = layout.scale(forImage: size)
            canvas.flash(CGRect(x: canvas.imageRect.minX, y: CGFloat(latest.lowerBound) * scale,
                                width: canvas.imageRect.width, height: max(2, CGFloat(latest.count) * scale)))
        }
    }

    /// 滚动位置变了：不是自己改的就是用户在翻。
    @objc private func clipScrolled(_ note: Notification) {
        guard !adjusting else { return }
        follow.userScrolled(offset: offset, maxOffset: maxOffset)
    }
}

/// 预览里的长图：靠上、水平居中，周围一圈细边；新接上的那段短暂高亮一下。
final class ScrollPreviewCanvas: NSView {
    var image: CGImage?
    var imageRect: CGRect = .zero
    private let highlight = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        highlight.wantsLayer = true
        highlight.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor
        highlight.alphaValue = 0
        addSubview(highlight)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, imageRect.width > 0, imageRect.height > 0 else { return }
        NSImage(cgImage: image, size: imageRect.size)
            .draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                  hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
        NSColor.separatorColor.setStroke()
        let border = NSBezierPath(rect: imageRect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
    }

    /// 新接上的那段淡淡地亮一下再退掉。
    func flash(_ rect: CGRect) {
        highlight.frame = rect
        highlight.alphaValue = 1
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.8
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            highlight.animator().alphaValue = 0
        }
    }

    /// 最近一次高亮的位置（自测核对用）。
    var highlightFrame: CGRect { highlight.frame }
}

/// 放进 SwiftUI 面板里用。
struct ScrollPreview: NSViewRepresentable {
    let frame: ScrollPreviewFrame?
    let onViewportChange: (CGSize) -> Void

    func makeNSView(context: Context) -> ScrollPreviewScrollView {
        let view = ScrollPreviewScrollView(frame: .zero)
        view.onViewportChange = onViewportChange
        return view
    }

    func updateNSView(_ view: ScrollPreviewScrollView, context: Context) {
        view.onViewportChange = onViewportChange
        view.show(frame)
    }

    /// 给多大占多大，不按图的长短撑大面板（不然长图会把面板撑出屏幕）。
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ScrollPreviewScrollView, context: Context) -> CGSize? {
        func finite(_ value: CGFloat?) -> CGFloat? { value.flatMap { $0.isFinite ? $0 : nil } }
        return CGSize(width: finite(proposal.width) ?? 200, height: finite(proposal.height) ?? 200)
    }
}
