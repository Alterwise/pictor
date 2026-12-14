import AVFoundation
import ImageIO
import PictorCore
import UniformTypeIdentifiers

/// 录完之后的处理：几条音轨混成一条、视频转 GIF、剪头尾。
enum MediaProcessing {
    enum ProcessingError: LocalizedError {
        case failed(String)
        var errorDescription: String? {
            if case let .failed(reason) = self { return reason }
            return nil
        }
    }

    // MARK: - 混音

    /// 系统声音和麦克风录成了两条音轨：混成一条（画面原样拷过去），很多播放器只放第一条音轨。
    static func mixAudioTracks(_ input: URL, to output: URL) async throws {
        let asset = AVURLAsset(url: input)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: videoTracks.isEmpty ? .m4a : .mp4)
        var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = []
        if let video = videoTracks.first {
            let readerOutput = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
            let hint = try await video.load(.formatDescriptions).first
            let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: hint)
            reader.add(readerOutput)
            writer.add(writerInput)
            pairs.append((readerOutput, writerInput))
        }
        if !audioTracks.isEmpty {
            let mix = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000,
            ])
            reader.add(mix)
            writer.add(writerInput)
            pairs.append((mix, writerInput))
        }
        guard reader.startReading(), writer.startWriting() else {
            throw ProcessingError.failed((reader.error ?? writer.error)?.localizedDescription ?? "mix")
        }
        writer.startSession(atSourceTime: .zero)
        await withTaskGroup(of: Void.self) { group in
            for (index, pair) in pairs.enumerated() {
                group.addTask {
                    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                        let queue = DispatchQueue(label: "io.github.maxiaoyancn.pictor.mix.\(index)")
                        pair.1.requestMediaDataWhenReady(on: queue) {
                            while pair.1.isReadyForMoreMediaData {
                                if let buffer = pair.0.copyNextSampleBuffer() {
                                    pair.1.append(buffer)
                                } else {
                                    pair.1.markAsFinished()
                                    continuation.resume()
                                    return
                                }
                            }
                        }
                    }
                }
            }
        }
        await writer.finishWriting()
        guard writer.status == .completed, reader.status == .completed else {
            throw ProcessingError.failed((writer.error ?? reader.error)?.localizedDescription ?? "mix")
        }
    }

    // MARK: - GIF

    /// 视频转 GIF：每秒 15 帧、最长边不超过 1280 像素，无限循环。
    static func makeGIF(from video: URL, to output: URL, fps: Int = 15) async throws {
        let asset = AVURLAsset(url: video)
        let duration = try await asset.load(.duration).seconds
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ProcessingError.failed("no video track")
        }
        let size = try await track.load(.naturalSize)
        let plan = GifPlan.make(duration: duration, fps: fps, sourceWidth: Int(size.width), sourceHeight: Int(size.height))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: plan.width, height: plan.height)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString,
                                                                plan.frameTimes.count, nil) else {
            throw ProcessingError.failed("gif destination")
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        var previous: CGImage?
        for (index, time) in plan.frameTimes.enumerated() {
            let image = (try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image) ?? previous
            guard let image else { continue }
            previous = image
            let delay = Double(plan.delays[index]) / 100
            CGImageDestinationAddImage(destination, image, [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay,
                    kCGImagePropertyGIFUnclampedDelayTime: delay,
                ],
            ] as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { throw ProcessingError.failed("gif finalize") }
    }

    /// GIF 每帧停多久（秒）。
    static func gifDelays(_ url: URL) -> [Double] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [] }
        return (0..<CGImageSourceGetCount(source)).map { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double)
            return delay ?? 0.1
        }
    }

    /// 剪 GIF：留下 [start, end) 里的帧，帧本身不重新编码。
    static func trimGIF(_ url: URL, start: Double, end: Double, to output: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw ProcessingError.failed("gif source") }
        let range = GifTrim.frames(delays: gifDelays(url), start: start, end: end)
        guard !range.isEmpty, let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString,
                                                                               range.count, nil) else {
            throw ProcessingError.failed("gif destination")
        }
        if let properties = CGImageSourceCopyProperties(source, nil) { CGImageDestinationSetProperties(destination, properties) }
        for index in range {
            CGImageDestinationAddImageFromSource(destination, source, index, CGImageSourceCopyPropertiesAtIndex(source, index, nil))
        }
        guard CGImageDestinationFinalize(destination) else { throw ProcessingError.failed("gif finalize") }
    }

    // MARK: - 剪视频、录音

    /// 剪掉开头和结尾另存一份（不重新编码）。
    static func trim(_ url: URL, start: Double, end: Double, to output: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw ProcessingError.failed("export session")
        }
        session.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                        end: CMTime(seconds: end, preferredTimescale: 600))
        let type: AVFileType = url.pathExtension.lowercased() == "m4a" ? .m4a : .mp4
        try await session.export(to: output, as: type)
    }

    /// 剪出来的新文件名：「原名 剪辑.mp4」，重名加「 (2)」。
    static func trimmedURL(for url: URL) -> URL {
        let folder = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent + " " + L10n.text("record.trimmedSuffix")
        let ext = url.pathExtension
        var candidate = folder.appendingPathComponent("\(stem).\(ext)")
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(stem) (\(number)).\(ext)")
            number += 1
        }
        return candidate
    }
}
