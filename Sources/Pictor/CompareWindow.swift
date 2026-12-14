import AppKit
import PictorCore
import SwiftUI

/// 两张截图对比：左右并排、叠在一起调上面那张的透明度、差异高亮（不同的像素标红，显示差异比例）。
/// 尺寸不同时按左上角对齐。窗口里能拖出测量框量像素。
@MainActor
final class CompareWindowController: NSObject, NSWindowDelegate {
    private var windows: [NSWindow] = []

    func open(_ first: URL, _ second: URL) {
        guard let a = HistoryStore.loadImage(first), let b = HistoryStore.loadImage(second) else {
            NSSound.beep()
            return
        }
        let model = CompareModel(a: a, b: b, nameA: first.deletingPathExtension().lastPathComponent,
                                 nameB: second.deletingPathExtension().lastPathComponent)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = L10n.text("compare.title")
        window.contentView = NSHostingView(rootView: CompareView(model: model))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        windows.append(window)
    }

    func windowWillClose(_ notification: Notification) {
        windows.removeAll { $0 === notification.object as? NSWindow }
    }
}

@MainActor
@Observable
final class CompareModel {
    enum Mode: String, CaseIterable { case sideBySide, overlay, difference }

    let a: CGImage
    let b: CGImage
    let nameA: String
    let nameB: String
    var mode: Mode = .sideBySide
    var opacity = 0.5
    var measuring = false
    var diff: PixelDiffResult?
    var diffImage: CGImage?

    init(a: CGImage, b: CGImage, nameA: String, nameB: String) {
        self.a = a
        self.b = b
        self.nameA = nameA
        self.nameB = nameB
        Task { await computeDiff() }
    }

    var canvasSize: CGSize { CGSize(width: max(a.width, b.width), height: max(a.height, b.height)) }

    private func computeDiff() async {
        let a = self.a, b = self.b
        let result = await Task.detached(priority: .userInitiated) { () -> (PixelDiffResult, CGImage?)? in
            guard let pa = Self.pixels(a), let pb = Self.pixels(b) else { return nil }
            let diff = PixelDiff.compare(pa, pb)
            return (diff, Self.maskImage(diff))
        }.value
        diff = result?.0
        diffImage = result?.1
    }

    nonisolated static func pixels(_ image: CGImage) -> PixelBuffer? {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? PixelBuffer(width: width, height: height, bytes: bytes) : nil
    }

    /// 不同的像素画成红色，其余透明。
    nonisolated static func maskImage(_ diff: PixelDiffResult) -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: diff.width * diff.height * 4)
        for (index, different) in diff.mask.enumerated() where different {
            bytes[index * 4] = 255
            bytes[index * 4 + 3] = 255
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: diff.width, height: diff.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: diff.width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

struct CompareView: View {
    @Bindable var model: CompareModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $model.mode) {
                    Text(L10n.text("compare.sideBySide")).tag(CompareModel.Mode.sideBySide)
                    Text(L10n.text("compare.overlay")).tag(CompareModel.Mode.overlay)
                    Text(L10n.text("compare.difference")).tag(CompareModel.Mode.difference)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 300)
                if model.mode == .overlay {
                    Text(L10n.text("compare.opacity")).foregroundStyle(.secondary)
                    Slider(value: $model.opacity, in: 0...1).frame(width: 160)
                }
                if model.mode == .difference {
                    if let diff = model.diff {
                        Text(L10n.format("compare.ratio", String(format: "%.2f%%", diff.ratio * 100)))
                            .monospacedDigit()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                Spacer()
                Toggle(isOn: $model.measuring) {
                    Label(L10n.text("tool.measure"), systemImage: "ruler")
                }
                .toggleStyle(.button)
                .help(L10n.text("compare.measureHint"))
            }
            .padding(10)
            Divider()
            GeometryReader { geometry in
                content(in: geometry.size)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .background(Color(nsColor: .underPageBackgroundColor))
            Divider()
            HStack {
                Text("A: \(model.nameA)  \(model.a.width)×\(model.a.height)")
                Spacer()
                Text("B: \(model.nameB)  \(model.b.width)×\(model.b.height)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .frame(minWidth: 760, minHeight: 480)
    }

    @ViewBuilder private func content(in size: CGSize) -> some View {
        let canvas = model.canvasSize
        switch model.mode {
        case .sideBySide:
            let k = min((size.width - 36) / 2 / canvas.width, (size.height - 24) / canvas.height, 1)
            HStack(alignment: .top, spacing: 12) {
                pane(model.a, canvas: canvas, k: k)
                pane(model.b, canvas: canvas, k: k)
            }
        case .overlay:
            let k = min((size.width - 24) / canvas.width, (size.height - 24) / canvas.height, 1)
            MeasureCanvas(width: canvas.width * k, height: canvas.height * k, pixelsPerPoint: 1 / k, enabled: model.measuring) {
                ZStack(alignment: .topLeading) {
                    image(model.a, k: k)
                    image(model.b, k: k).opacity(model.opacity)
                }
            }
        case .difference:
            let k = min((size.width - 24) / canvas.width, (size.height - 24) / canvas.height, 1)
            MeasureCanvas(width: canvas.width * k, height: canvas.height * k, pixelsPerPoint: 1 / k, enabled: model.measuring) {
                ZStack(alignment: .topLeading) {
                    image(model.a, k: k).opacity(0.3)
                    if let mask = model.diffImage { image(mask, k: k) }
                }
            }
        }
    }

    private func pane(_ cgImage: CGImage, canvas: CGSize, k: CGFloat) -> some View {
        MeasureCanvas(width: canvas.width * k, height: canvas.height * k, pixelsPerPoint: 1 / k, enabled: model.measuring) {
            ZStack(alignment: .topLeading) {
                Color.clear
                image(cgImage, k: k)
            }
        }
    }

    private func image(_ cgImage: CGImage, k: CGFloat) -> some View {
        Image(decorative: cgImage, scale: 1)
            .resizable()
            .interpolation(k < 1 ? .medium : .none)
            .frame(width: CGFloat(cgImage.width) * k, height: CGFloat(cgImage.height) * k)
    }
}

/// 测量：在图上拖一个框，显示它的像素宽、高和对角线长度。
private struct MeasureCanvas<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    let pixelsPerPoint: CGFloat
    let enabled: Bool
    @ViewBuilder let content: () -> Content
    @State private var start: CGPoint?
    @State private var end: CGPoint?

    var body: some View {
        ZStack(alignment: .topLeading) {
            content()
            if enabled, let start, let end {
                let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
                Path { $0.addRect(rect) }
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                Path { path in
                    path.move(to: start)
                    path.addLine(to: end)
                }
                .stroke(Color.orange.opacity(0.7), lineWidth: 1)
                Text(label(rect))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.orange))
                    .foregroundStyle(.white)
                    .position(x: rect.midX, y: max(10, rect.minY - 12))
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2).onChanged { value in
            guard enabled else { return }
            start = value.startLocation
            end = CGPoint(x: min(max(0, value.location.x), width), y: min(max(0, value.location.y), height))
        })
        .onChange(of: enabled) { if !enabled { start = nil; end = nil } }
    }

    private func label(_ rect: CGRect) -> String {
        let w = Int((rect.width * pixelsPerPoint).rounded()), h = Int((rect.height * pixelsPerPoint).rounded())
        let length = Int((hypot(rect.width, rect.height) * pixelsPerPoint).rounded())
        return "\(w) × \(h) px · \(length) px"
    }
}
