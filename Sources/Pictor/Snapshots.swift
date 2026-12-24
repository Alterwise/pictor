import AppKit
import AppUpdater
import PictorCore
import SwiftUI

/// 调试用：把界面渲染成 PNG（pictor --snapshot <目录>），不需要录屏权限也能检查布局、文案和标注画得对不对。
@MainActor
enum Snapshots {
    static func render(to directory: URL) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let language = Bundle.main.preferredLocalizations.first ?? "en"

        let permission = ScreenPermission()
        for granted in [false, true] {
            let view = OnboardingView(isGranted: granted, onOpenSettings: {}, onRelaunch: {}, onDone: {})
            write(onboardingShot(view), "onboarding-\(granted ? "ready" : "waiting")-\(language)", directory)
        }

        let suiteName = "io.github.maxiaoyancn.pictor.snapshots"
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        defaults.removePersistentDomain(forName: suiteName)
        let settings = AppSettings(defaults: defaults)
        let context = SettingsContext(settings: settings, permission: permission, updates: sampleUpdates(defaults), onRecordingChanged: { _ in })
        for tab in SettingsTab.allCases {
            for (appearance, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                let window = ScreenshotWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                SettingsWindowController.configure(window, context: context, selected: tab)
                write(WindowCapture.png(of: window), "settings-\(tab.rawValue)-\(name)-\(language)", directory)
            }
        }

        let notes = ["zh-Hans": "- 可以检查更新了，点「更新」会自己下载、校验、替换并重新打开。\n- 长截图滚得更稳。",
                     "en": "- Pictor can now update itself: it downloads, checks and installs the new version, then reopens.\n- Scrolling capture is more reliable."]
        for preview in UpdatePreview.allCases {
            for (appearance, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                let window = preview.window(updates: sampleUpdates(defaults), notes: notes, type: ScreenshotWindow.self)
                window.appearance = NSAppearance(named: appearance)
                write(WindowCapture.png(of: window), "update-\(preview.rawValue)-\(name)-\(language)", directory)
            }
        }

        write(toolbarShot(tool: .rectangle, settings: settings), "toolbar-rectangle-\(language)", directory)
        write(toolbarShot(tool: .mosaic, settings: settings), "toolbar-mosaic-\(language)", directory)
        write(annotationSample(), "annotations-sample", directory)
        for (name, shot) in recognitionShots() { write(shot, "recognition-\(name)-\(language)", directory) }
        for (name, shot) in recordingShots() { write(shot, "\(name)-\(language)", directory) }
        for (name, shot) in outputShots() { write(shot, "\(name)-\(language)", directory) }
        for (name, shot) in ReadmeShots.all(language: language) { write(shot, "readme-\(name)", directory) }
        for (name, shot) in ArrowShots.all() { write(shot, name, directory) }
        write(toolbarShot(tool: .arrow, settings: settings), "toolbar-arrow-\(language)", directory)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private static func sampleUpdates(_ defaults: UserDefaults) -> UpdateController {
        UpdateController(options: Updates.options, localization: Updates.localization, defaults: defaults)
    }

    /// 识别面板里语言包提示的几种状态。用假的进度，不调系统翻译、不碰剪贴板和语言包。
    private static func recognitionShots() -> [(String, Data?)] {
        var downloading = LanguagePackProgress(installed: false, now: 0)
        downloading.update(installed: false, now: 23)
        var installed = LanguagePackProgress(installed: false, now: 0)
        installed.update(installed: true, now: 77)
        var cancelled = LanguagePackProgress(installed: false, now: 0)
        cancelled.fail(installed: false)
        let states: [(String, LanguagePackProgress, Bool, String?)] = [
            ("pack-downloading", downloading, true, nil),
            ("pack-installed", installed, true, nil),
            ("pack-not-downloaded", cancelled, false, L10n.text("recognition.packNotDownloaded")),
        ]
        return states.map { name, progress, translating, error in
            // 用空文字建模型，免得初始化时把文字复制到剪贴板；建好再填。
            let model = RecognitionModel(text: "", translateNow: false, targetOverride: nil)
            model.text = "日常文字：截图工具测试"
            model.pack = progress
            model.translating = translating
            model.error = error
            let host = NSHostingView(rootView: RecognitionView(model: model, onClose: {}))
            let window = ScreenshotWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 440),
                                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .aqua)
            window.title = L10n.text("recognition.titleTranslate")
            window.contentView = host
            window.setContentSize(NSSize(width: 440, height: 440))
            return (name, WindowCapture.png(of: window))
        }
    }

    /// 录屏控制条、录音控制条、屏幕标注工具条。
    private static func recordingShots() -> [(String, Data?)] {
        func shot<V: View>(_ view: V) -> Data? {
            let host = NSHostingView(rootView: view.padding(16))
            let window = ScreenshotWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .aqua)
            window.backgroundColor = NSColor(calibratedWhite: 0.55, alpha: 1)
            window.contentView = host
            window.setContentSize(host.fittingSize)
            return WindowCapture.png(of: window)
        }
        let plain = RecordingSetupModel(options: RecordingOptions(format: .mp4, clickHighlight: true, showKeys: false), isWindow: false)
        plain.options.systemAudio = true
        let note = RecordingSetupModel(options: RecordingOptions(format: .mp4, clickHighlight: false, showKeys: false), isWindow: false)
        note.note = .needsInputMonitoring
        let window = RecordingSetupModel(options: RecordingOptions(format: .gif, clickHighlight: false, showKeys: false), isWindow: true)
        let audio = AudioSetupModel()
        return [
            ("record-setup", shot(RecordingSetupView(model: plain, onStart: {}, onCancel: {}))),
            ("record-setup-note", shot(RecordingSetupView(model: note, onStart: {}, onCancel: {}))),
            ("record-setup-window-gif", shot(RecordingSetupView(model: window, onStart: {}, onCancel: {}))),
            ("audio-setup", shot(AudioSetupView(model: audio, onStart: {}, onCancel: {}))),
            ("annotate-toolbar", shot(ScreenAnnotationToolbar(model: ScreenAnnotationModel(), onUndo: {}, onClear: {}, onClose: {}))),
        ]
    }

    /// 第 4 期：美化、四种外壳、美化面板、对比窗口、长截图面板。
    private static func outputShots() -> [(String, Data?)] {
        guard let data = annotationSample(), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let sample = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
        var shots: [(String, Data?)] = []
        var options = BeautifyOptions(preset: .mist, customColor: RGBA(r: 0.2, g: 0.5, b: 0.9), padding: 64, radius: 12,
                                      shadow: true, ratio: .auto, frame: nil)
        shots.append(("beautify-mist", BeautifyRenderer.render(sample, scale: 2, options: options).flatMap(ImageOutput.pngData)))
        options.preset = .sunset
        options.ratio = .wide
        shots.append(("beautify-sunset-16x9", BeautifyRenderer.render(sample, scale: 2, options: options).flatMap(ImageOutput.pngData)))
        options.preset = .ocean
        options.ratio = .auto
        options.padding = 80
        for frame in DeviceFrame.allCases {
            options.frame = frame
            shots.append(("frame-\(frame.rawValue)", BeautifyRenderer.render(sample, scale: 2, options: options).flatMap(ImageOutput.pngData)))
        }
        let suite = "io.github.maxiaoyancn.pictor.snapshots.beautify"
        if let defaults = UserDefaults(suiteName: suite) {
            defaults.removePersistentDomain(forName: suite)
            let settings = AppSettings(defaults: defaults)
            for deviceFrame in [false, true] {
                let model = BeautifyModel(image: sample, scale: 2, deviceFrame: deviceFrame, settings: settings)
                let host = NSHostingView(rootView: BeautifyView(model: model, onDone: {}, onCancel: {}))
                let window = ScreenshotWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 620), styleMask: [.titled, .closable],
                                              backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .aqua)
                window.contentView = host
                window.setContentSize(NSSize(width: 980, height: 620))
                shots.append((deviceFrame ? "beautify-panel-frame" : "beautify-panel", WindowCapture.png(of: window)))
            }
            defaults.removePersistentDomain(forName: suite)
        }
        // 对比：同一张图，右下角改了一块。
        let changed: CGImage? = {
            let width = sample.width, height = sample.height
            guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(sample, in: CGRect(x: 0, y: 0, width: width, height: height))
            ctx.setFillColor(NSColor.systemTeal.cgColor)
            ctx.fill(CGRect(x: width - 260, y: 60, width: 180, height: 70))
            return ctx.makeImage()
        }()
        if let changed {
            let model = CompareModel(a: sample, b: changed, nameA: "A", nameB: "B")
            if let pa = CompareModel.pixels(sample), let pb = CompareModel.pixels(changed) {
                let diff = PixelDiff.compare(pa, pb)
                model.diff = diff
                model.diffImage = CompareModel.maskImage(diff)
            }
            for mode in CompareModel.Mode.allCases {
                model.mode = mode
                let host = NSHostingView(rootView: CompareView(model: model))
                let window = ScreenshotWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 640), styleMask: [.titled, .closable],
                                              backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .aqua)
                window.contentView = host
                window.setContentSize(NSSize(width: 1100, height: 640))
                shots.append(("compare-\(mode.rawValue)", WindowCapture.png(of: window)))
            }
        }
        let scrollModel = ScrollCaptureModel()
        scrollModel.status = .mismatch
        scrollModel.height = 4210
        // 长到要在预览里滚动的一张图（示例图竖着接 6 遍）：看缩到最窄后宽度不变、停在最底下。
        let tall: CGImage? = {
            let w = sample.width, h = sample.height * 6
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
            for i in 0..<6 { ctx.draw(sample, in: CGRect(x: 0, y: i * sample.height, width: w, height: sample.height)) }
            return ctx.makeImage()
        }()
        if let tall {
            scrollModel.preview = ScrollPreviewFrame(image: tall, imageSize: CGSize(width: tall.width, height: tall.height),
                                                     pixelsPerPoint: 2, latest: (tall.height - sample.height / 3)..<tall.height,
                                                     appendCount: 0)
        }
        scrollModel.needsAccessibility = true
        let host = NSHostingView(rootView: ScrollCaptureView(model: scrollModel, onAuto: {}, onDone: {}, onCancel: {}))
        host.sizingOptions = []  // 和正式面板一样：大小固定，不按内容撑大。
        let window = ScreenshotWindow(contentRect: NSRect(x: 0, y: 0, width: 250, height: 520), styleMask: [.borderless],
                                      backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = NSColor(calibratedWhite: 0.55, alpha: 1)
        window.contentView = host
        window.setContentSize(NSSize(width: 250, height: 520))
        shots.append(("scroll-panel", WindowCapture.png(of: window)))
        return shots
    }

    private static func onboardingShot(_ view: OnboardingView) -> Data? {
        let host = NSHostingView(rootView: view)
        let window = ScreenshotWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                                      backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        return WindowCapture.png(of: window)
    }

    private static func toolbarShot(tool: AnnotationTool, settings: AppSettings) -> Data? {
        let toolbar = ToolbarView(frame: .zero)
        toolbar.setSelectedTool(tool)
        toolbar.setUndoState(canUndo: true, canRedo: false)
        toolbar.showStyle(for: tool, style: settings.style(for: tool), brushMode: false, measureRectMode: false)
        let size = toolbar.totalSize
        let backdrop = NSView(frame: NSRect(x: 0, y: 0, width: size.width + 40, height: size.height + 40))
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = NSColor(srgbRed: 0.35, green: 0.45, blue: 0.6, alpha: 1).cgColor
        toolbar.frame = NSRect(x: 20, y: 20, width: size.width, height: size.height)
        backdrop.addSubview(toolbar)
        let window = ScreenshotWindow(contentRect: backdrop.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = backdrop
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        guard let rep = backdrop.bitmapImageRepForCachingDisplay(in: backdrop.bounds) else { return nil }
        backdrop.cacheDisplay(in: backdrop.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// 在一张合成的底图上把每种标注都画一遍，再走导出流程，检查画得对不对。
    static func annotationSample() -> Data? {
        let scale: CGFloat = 2
        let size = CGSize(width: 640, height: 400)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // 底图：渐变加几行字，方便看马赛克、模糊、放大镜的效果。
        let gradient = CGGradient(colorsSpace: space, colors: [NSColor.systemTeal.cgColor, NSColor.systemIndigo.cgColor] as CFArray,
                                  locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width * scale, y: size.height * scale), options: [])
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for row in 0..<8 {
            NSAttributedString(string: "Pictor sample line \(row + 1)  name at example dot org  0123456789",
                               attributes: [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.white])
                .draw(at: CGPoint(x: 20, y: 40 + CGFloat(row) * 96))
        }
        NSGraphicsContext.current = nil
        guard let base = ctx.makeImage() else { return nil }

        let model = CanvasModel(baseImage: base, scale: scale)
        func style(_ tool: AnnotationTool) -> AnnotationStyle { tool.defaultStyle }
        model.document.add(.rectangle(CGRect(x: 20, y: 20, width: 120, height: 70)), style: style(.rectangle))
        model.document.add(.ellipse(CGRect(x: 160, y: 20, width: 120, height: 70)), style: style(.ellipse))
        model.document.add(.arrow(from: CGPoint(x: 300, y: 90), to: CGPoint(x: 400, y: 30)), style: style(.arrow))
        model.document.add(.line(from: CGPoint(x: 420, y: 30), to: CGPoint(x: 500, y: 90)), style: style(.line))
        model.document.add(.pen([CGPoint(x: 520, y: 30), CGPoint(x: 560, y: 80), CGPoint(x: 600, y: 40)]), style: style(.pen))
        model.document.add(.highlighter([CGPoint(x: 20, y: 130), CGPoint(x: 260, y: 130)]), style: style(.highlighter))
        let textStyle = style(.text)
        model.document.add(.text(origin: CGPoint(x: 280, y: 115), string: "文字 Text",
                                 size: AnnotationRenderer.textSize("文字 Text", style: textStyle)), style: textStyle)
        for i in 0..<3 {
            model.document.add(.counter(center: CGPoint(x: 460 + CGFloat(i) * 40, y: 130), number: 0), style: style(.counter))
        }
        model.document.add(.mosaic(CGRect(x: 20, y: 170, width: 180, height: 60)), style: style(.mosaic))
        model.document.add(.blur(CGRect(x: 220, y: 170, width: 180, height: 60)), style: style(.blur))
        model.document.add(.mosaicBrush([CGPoint(x: 420, y: 200), CGPoint(x: 600, y: 200)], width: 28), style: style(.mosaic))
        model.document.add(.magnifier(source: CGRect(x: 30, y: 300, width: 40, height: 40), center: CGPoint(x: 90, y: 320), zoom: 2),
                           style: style(.magnifier))
        model.document.add(.spotlight(CGRect(x: 180, y: 260, width: 160, height: 60)), style: style(.spotlight))
        model.document.add(.measureLine(from: CGPoint(x: 370, y: 300), to: CGPoint(x: 600, y: 300)), style: style(.measure))
        model.document.add(.measureRect(CGRect(x: 380, y: 330, width: 200, height: 50)), style: style(.measure))
        guard let image = CanvasExporter.image(of: model, includeMeasure: true) else { return nil }
        return ImageOutput.pngData(image)
    }

    private static func write(_ data: Data?, _ name: String, _ directory: URL) {
        guard let data else {
            print("snapshot failed: \(name)")
            return
        }
        let url = directory.appendingPathComponent("\(name).png")
        try? data.write(to: url)
        print("wrote \(url.path)")
    }
}
