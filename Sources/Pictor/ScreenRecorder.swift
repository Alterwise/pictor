import AVFoundation
import CoreMedia
import PictorCore
import ScreenCaptureKit

/// 录制引擎：ScreenCaptureKit 送来画面、系统声音、麦克风，AVAssetWriter 写成文件。
/// 录屏写 MP4（画面 + 每路声音一条音轨），只录声音时写 m4a。暂停时丢掉这段，之后的时间往前挪。
/// 回调都在自己的串行队列上，状态只在这个队列里改。
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Setup {
        let filter: SCContentFilter
        /// 录区域时的范围（屏内坐标，点）；录窗口、只录声音时为 nil。
        let sourceRect: CGRect?
        let pixelWidth: Int
        let pixelHeight: Int
        let fps: Int
        let writesVideo: Bool
        let systemAudio: Bool
        let microphone: Bool
        let microphoneID: String?
        let ignoresWindowShadow: Bool
        let output: URL
        /// 每点几像素（画点击圈用）。
        var scale: CGFloat = 2
    }

    enum RecorderError: LocalizedError {
        case cannotWrite(String)
        case nothingRecorded

        var errorDescription: String? {
            switch self {
            case let .cannotWrite(reason): return reason
            case .nothingRecorded: return L10n.text("record.nothingRecorded")
            }
        }
    }

    private let queue = DispatchQueue(label: "io.github.maxiaoyancn.pictor.recorder")
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?
    private var writesVideo = true
    private var timeline = PauseTimeline()
    private var sessionStarted = false
    private var lastVideo: CMSampleBuffer?
    private var lastVideoTime = -Double.infinity
    /// 点击高亮：最近的点击（视频时间）、补帧用的干净上一帧、补帧计时器、每点几像素。都只在 queue 上用。
    private var clicks: [ClickRingDrawer.Click] = []
    private var cleanLast: CVPixelBuffer?
    private var clickTimer: DispatchSourceTimer?
    private var scale: CGFloat = 2
    /// 录到一半流断了（比如录的窗口关了）时通知，参数是错误。在主线程调。
    var onStreamStopped: ((Error) -> Void)?

    static var hostNow: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    func start(_ setup: Setup) async throws {
        let writer = try AVAssetWriter(outputURL: setup.output, fileType: setup.writesVideo ? .mp4 : .m4a)
        var video: AVAssetWriterInput?
        if setup.writesVideo {
            let codec = RecordingGeometry.codec(pixelWidth: setup.pixelWidth, pixelHeight: setup.pixelHeight)
            let pixelsPerSecond = Double(setup.pixelWidth * setup.pixelHeight * setup.fps)
            let bitRate = max(2_000_000, pixelsPerSecond * (codec == .h264 ? 0.08 : 0.05))
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: codec == .h264 ? AVVideoCodecType.h264 : AVVideoCodecType.hevc,
                AVVideoWidthKey: setup.pixelWidth,
                AVVideoHeightKey: setup.pixelHeight,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: Int(bitRate),
                    AVVideoExpectedSourceFrameRateKey: setup.fps,
                    AVVideoMaxKeyFrameIntervalKey: setup.fps * 2,
                ],
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw RecorderError.cannotWrite("video input") }
            writer.add(input)
            video = input
        }
        func audio(channels: Int, bitRate: Int) throws -> AVAssetWriterInput {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: bitRate,
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw RecorderError.cannotWrite("audio input") }
            writer.add(input)
            return input
        }
        let systemInput = setup.systemAudio ? try audio(channels: 2, bitRate: 160_000) : nil
        let micInput = setup.microphone ? try audio(channels: 1, bitRate: 96_000) : nil
        guard writer.startWriting() else {
            throw RecorderError.cannotWrite(writer.error?.localizedDescription ?? "startWriting")
        }

        let config = SCStreamConfiguration()
        if setup.writesVideo {
            config.width = setup.pixelWidth
            config.height = setup.pixelHeight
            if let rect = setup.sourceRect { config.sourceRect = rect }
            config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(setup.fps))
            config.showsCursor = true
            config.scalesToFit = true
            config.ignoreShadowsSingleWindow = setup.ignoresWindowShadow
        } else {
            // 只录声音：画面要最小的，每秒一帧，不写进文件。
            config.width = 16
            config.height = 16
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            config.showsCursor = false
        }
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 6
        if setup.systemAudio {
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 48_000
            config.channelCount = 2
        }
        if setup.microphone {
            config.captureMicrophone = true
            if let id = setup.microphoneID { config.microphoneCaptureDeviceID = id }
        }

        let stream = SCStream(filter: setup.filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if setup.systemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if setup.microphone { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }

        queue.sync {
            self.writer = writer
            self.videoInput = video
            self.audioInput = systemInput
            self.micInput = micInput
            self.writesVideo = setup.writesVideo
            self.scale = setup.scale
        }
        do {
            try await stream.startCapture()
        } catch {
            writer.cancelWriting()
            throw error
        }
        self.stream = stream
    }

    /// 录制中换过滤器（比如中途开了屏幕标注，要把标注窗口录进去）。
    func update(filter: SCContentFilter) async {
        try? await stream?.updateContentFilter(filter)
    }

    /// 记一次点击（像素，左上原点）。之后 0.6 秒里写进视频的每一帧都画上圈；画面不动时也会补帧，让圈的动画完整。
    func addClick(at point: CGPoint) {
        let now = Self.hostNow
        queue.async {
            guard self.writesVideo, self.sessionStarted, let time = self.timeline.adjusted(now) else { return }
            self.clicks.append(ClickRingDrawer.Click(point: point, time: time))
            self.startClickTimer()
        }
    }

    private func startClickTimer() {
        guard clickTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(33))
        timer.setEventHandler { [weak self] in self?.fillClickFrame() }
        timer.resume()
        clickTimer = timer
    }

    /// 补帧：圈还没淡完、又有一阵没来新画面时，拿干净的上一帧画上圈写进去。
    private func fillClickFrame() {
        guard let time = timeline.adjusted(Self.hostNow) else { return }
        clicks.removeAll { time - $0.time >= ClickRing.duration }
        guard !clicks.isEmpty else {
            clickTimer?.cancel()
            clickTimer = nil
            cleanLast = nil
            return
        }
        guard time - lastVideoTime >= 0.03, let input = videoInput, input.isReadyForMoreMediaData,
              let base = cleanLast ?? lastVideo?.imageBuffer, let frame = ClickRingDrawer.copy(base) else { return }
        if cleanLast == nil { cleanLast = ClickRingDrawer.copy(base) }
        ClickRingDrawer.draw(clicks, at: time, scale: scale, on: frame)
        guard let sample = ClickRingDrawer.sampleBuffer(frame, at: time), input.append(sample) else { return }
        lastVideoTime = time
    }

    func pause() {
        let now = Self.hostNow
        queue.async { self.timeline.pause(at: now) }
    }

    func resume() {
        let now = Self.hostNow
        queue.async { self.timeline.resume(at: now) }
    }

    /// 停止并写完文件。一帧都没录到时删掉文件、抛 nothingRecorded。
    func stop() async throws {
        let stopTime = Self.hostNow
        if let stream { try? await stream.stopCapture() }
        stream = nil
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let writer = self.writer else {
                    continuation.resume(throwing: RecorderError.nothingRecorded)
                    return
                }
                self.writer = nil
                guard self.sessionStarted, writer.status == .writing else {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: writer.outputURL)
                    continuation.resume(throwing: writer.error ?? RecorderError.nothingRecorded)
                    return
                }
                let end = self.timeline.end(at: stopTime)
                // 画面最后一段没变化时没有新帧：把最后一帧补到停止的时刻，视频长度才对。
                if let last = self.lastVideo, end - self.lastVideoTime > 0.05,
                   let copy = Self.retimed(last, to: end), self.videoInput?.isReadyForMoreMediaData == true {
                    self.videoInput?.append(copy)
                }
                self.lastVideo = nil
                self.clickTimer?.cancel()
                self.clickTimer = nil
                self.clicks = []
                self.cleanLast = nil
                self.videoInput?.markAsFinished()
                self.audioInput?.markAsFinished()
                self.micInput?.markAsFinished()
                writer.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 1_000_000_000))
                writer.finishWriting {
                    if writer.status == .completed {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: writer.error ?? RecorderError.cannotWrite("finishWriting"))
                    }
                }
            }
        }
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid, let writer, writer.status == .writing else { return }
        switch type {
        case .screen:
            guard writesVideo, Self.isCompleteFrame(sampleBuffer) else { return }
            let time = sampleBuffer.presentationTimeStamp.seconds
            guard let adjusted = timeline.adjusted(time) else { return }
            if !sessionStarted {
                writer.startSession(atSourceTime: CMTime(seconds: adjusted, preferredTimescale: 1_000_000_000))
                sessionStarted = true
            }
            guard adjusted > lastVideoTime, let input = videoInput, input.isReadyForMoreMediaData,
                  let buffer = Self.retimed(sampleBuffer, to: adjusted) else { return }
            if !clicks.isEmpty, let pixels = buffer.imageBuffer {
                // 有点击圈要画：先留一份干净的给补帧用，再在这一帧上画圈。
                cleanLast = ClickRingDrawer.copy(pixels)
                ClickRingDrawer.draw(clicks, at: adjusted, scale: scale, on: pixels)
            }
            if input.append(buffer) {
                lastVideo = buffer
                lastVideoTime = adjusted
            }
        case .audio:
            appendAudio(sampleBuffer, to: audioInput, writer: writer)
        case .microphone:
            appendAudio(sampleBuffer, to: micInput, writer: writer)
        @unknown default:
            break
        }
    }

    private func appendAudio(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput?, writer: AVAssetWriter) {
        guard let input else { return }
        let time = sampleBuffer.presentationTimeStamp.seconds
        guard let adjusted = timeline.adjusted(time) else { return }
        if !sessionStarted {
            // 录屏时等第一帧画面再开始；只录声音时从第一段声音开始。
            guard !writesVideo else { return }
            writer.startSession(atSourceTime: CMTime(seconds: adjusted, preferredTimescale: 1_000_000_000))
            sessionStarted = true
        }
        guard input.isReadyForMoreMediaData, let buffer = Self.retimed(sampleBuffer, to: adjusted) else { return }
        input.append(buffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.onStreamStopped?(error) }
    }

    // MARK: - 工具

    private static func isCompleteFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete && sampleBuffer.imageBuffer != nil
    }

    /// 把一段采样整体挪到新的开始时间（暂停后往前挪）。
    private static func retimed(_ sampleBuffer: CMSampleBuffer, to seconds: Double) -> CMSampleBuffer? {
        let original = sampleBuffer.presentationTimeStamp
        let target = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
        let shift = CMTimeSubtract(original, target)
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        guard count > 0 else { return nil }
        var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: count, arrayToFill: &timings, entriesNeededOut: &count)
        for index in timings.indices {
            timings[index].presentationTimeStamp = CMTimeSubtract(timings[index].presentationTimeStamp, shift)
            if timings[index].decodeTimeStamp.isValid {
                timings[index].decodeTimeStamp = CMTimeSubtract(timings[index].decodeTimeStamp, shift)
            }
        }
        var output: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sampleBuffer, sampleTimingEntryCount: count,
                                              sampleTimingArray: &timings, sampleBufferOut: &output)
        return output
    }
}
