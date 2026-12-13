import AppKit
import ImageIO
import Observation
import PictorCore

/// 截图历史：读保存文件夹里的图片，后台识别每张图里的文字建索引，按关键词搜。
/// 文件夹里增删文件（包括在 Finder 里删）会自动跟上。
@MainActor
@Observable
final class HistoryStore {
    @ObservationIgnored private let settings: AppSettings
    private(set) var index = HistoryIndex()
    /// 还没识别完文字的张数（历史窗口里显示进度用）。
    private(set) var pendingCount = 0
    @ObservationIgnored private var recognizing = false
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var watchedFolder: URL?
    @ObservationIgnored private var refreshScheduled = false
    @ObservationIgnored private var thumbnails: [String: NSImage] = [:]

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic"]

    private var indexURL: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Pictor", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("history-index.json")
    }

    init(settings: AppSettings) {
        self.settings = settings
        if let data = try? Data(contentsOf: indexURL), let saved = try? JSONDecoder().decode(HistoryIndex.self, from: data) {
            index = saved
        }
    }

    var folder: URL { settings.saveFolder }

    func url(for name: String) -> URL { folder.appendingPathComponent(name) }

    /// 最近 n 张。
    func recent(_ n: Int) -> [URL] { index.names.prefix(n).map(url(for:)) }

    func search(_ query: String) -> [String] { index.search(query) }

    /// 和文件夹对齐，再在后台识别新图的文字。
    func refresh() {
        startWatching()
        let files = Self.imageFiles(in: folder)
        let pending = index.sync(files)
        let present = Set(files.map(\.path))
        thumbnails = thumbnails.filter { present.contains($0.key) }
        pendingCount = pending.count
        save()
        recognize(pending)
    }

    static func imageFiles(in folder: URL) -> [StoredFile] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { url in
            guard imageExtensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let date = values.contentModificationDate else { return nil }
            return StoredFile(path: url.lastPathComponent, modified: date)
        }
    }

    private func recognize(_ names: [String]) {
        guard !recognizing, !names.isEmpty else { return }
        recognizing = true
        Task { @MainActor in
            for name in names {
                guard let image = Self.loadImage(url(for: name), maxPixel: 4096) else {
                    index.setText("", for: name)
                    continue
                }
                let lines = await TextRecognizer.recognize(image)
                index.setText(TextRecognizer.text(of: lines), for: name)
                pendingCount = max(0, pendingCount - 1)
            }
            save()
            recognizing = false
            // 识别期间又来了新图，接着识别。
            let more = index.sync(Self.imageFiles(in: folder))
            pendingCount = more.count
            if !more.isEmpty { recognize(more) }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(index) { try? data.write(to: indexURL, options: .atomic) }
    }

    /// 缩略图（缓存）。
    func thumbnail(for name: String, maxPixel: Int) -> NSImage? {
        let key = "\(name)#\(maxPixel)"
        if let cached = thumbnails[key] { return cached }
        guard let cg = Self.loadImage(url(for: name), maxPixel: maxPixel) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        thumbnails[key] = image
        return image
    }

    static func loadImage(_ url: URL, maxPixel: Int? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        guard let maxPixel else { return CGImageSourceCreateImageAtIndex(source, 0, nil) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// 盯着保存文件夹，有变化就重新对齐（半秒内的多次变化只算一次）。
    private func startWatching() {
        guard watchedFolder != folder else { return }
        watcher?.cancel()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename],
                                                               queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
        watchedFolder = folder
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refreshScheduled = false
            self?.refresh()
        }
    }
}
