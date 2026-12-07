import AVFoundation
import CoreMedia
import Foundation

/// Apple's hardware encoder via AVAssetReader/AVAssetWriter (from QuickConvert), used when
/// ffmpeg isn't installed or "Apple hardware" is chosen. Bakes rotation, scales, caps the frame
/// rate and tone maps HDR to Rec.709.
final class AppleTranscoder {
    struct Options {
        var maxLongEdge: Int?
        var bitsPerPixel: Double
        var audioBitrate: Int
        var maxFrameRate: Double?
        var useHEVC: Bool
        var stripMetadata: Bool
    }

    private let token: CancelToken
    init(token: CancelToken) { self.token = token }
    var isCancelled: Bool { token.isCancelled }

    /// Transcodes `input` to `output` (which must not exist). `progress` is called on an
    /// arbitrary queue with 0...1.
    func run(input: URL, output: URL, options: Options,
             progress: @escaping (Double) -> Void) async throws {
        let asset = AVURLAsset(url: input, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let duration = try await asset.load(.duration)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw OptError.failed("No video track found")
        }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first

        let (naturalSize, preferredTransform, nominalFrameRate, sourceDataRate) =
            try await videoTrack.load(.naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate)

        // --- Geometry: apply the track transform, then scale to fit maxLongEdge. ---
        let displayRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let displaySize = CGSize(width: abs(displayRect.width), height: abs(displayRect.height))
        guard displaySize.width > 0, displaySize.height > 0 else {
            throw OptError.failed("Video has zero size")
        }

        var scale = 1.0
        if let maxEdge = options.maxLongEdge {
            let longEdge = max(displaySize.width, displaySize.height)
            if longEdge > CGFloat(maxEdge) { scale = CGFloat(maxEdge) / longEdge }
        }
        // Encoders want even dimensions.
        let outWidth = max(16, Int((displaySize.width * scale / 2).rounded()) * 2)
        let outHeight = max(16, Int((displaySize.height * scale / 2).rounded()) * 2)
        let renderSize = CGSize(width: outWidth, height: outHeight)

        // Effective scale after even-rounding, so the frame exactly fills the canvas.
        let sx = CGFloat(outWidth) / displaySize.width
        let sy = CGFloat(outHeight) / displaySize.height

        var sourceFPS = Double(nominalFrameRate)
        if !(sourceFPS > 0) { sourceFPS = 30 }
        let outFPS = min(sourceFPS, options.maxFrameRate ?? sourceFPS)

        // --- Video composition: bakes rotation, scaling and HDR -> SDR tone mapping. ---
        let composition = AVMutableVideoComposition()
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, outFPS.rounded())))
        // Tagging the composition with Rec.709 makes the compositor tone map PQ/HLG sources
        // instead of producing the washed-out look of a raw 10-bit -> 8-bit conversion.
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        // transform -> move into the positive quadrant -> scale to the render canvas
        let normalize = CGAffineTransform(translationX: -displayRect.origin.x, y: -displayRect.origin.y)
        let resize = CGAffineTransform(scaleX: sx, y: sy)
        layer.setTransform(preferredTransform.concatenating(normalize).concatenating(resize), at: .zero)
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]

        // --- Bitrate ---
        var bitrate = Double(outWidth * outHeight) * outFPS * options.bitsPerPixel
        if options.useHEVC { bitrate *= 0.65 }
        // Never spend more than the source already does.
        if sourceDataRate > 0 {
            bitrate = min(bitrate, Double(sourceDataRate) * 0.9)
        }
        let targetBitrate = Int(max(350_000, min(bitrate, 60_000_000)))

        // --- Reader ---
        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [videoTrack],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String:
                                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        )
        videoOutput.videoComposition = composition
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw OptError.failed("Cannot read video") }
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderTrackOutput?
        var outChannels = 0
        if let audioTrack {
            outChannels = min(2, await Self.channelCount(of: audioTrack))
            if outChannels > 0 {
                var pcm: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                    AVSampleRateKey: 48_000,
                    AVNumberOfChannelsKey: outChannels,
                ]
                // A layout is required so multichannel sources get downmixed rather than rejected.
                pcm[AVChannelLayoutKey] = Self.channelLayoutData(channels: outChannels)
                let out = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcm)
                out.alwaysCopiesSampleData = false
                if reader.canAdd(out) {
                    reader.add(out)
                    audioOutput = out
                }
            }
        }

        // --- Writer ---
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true  // faststart: plays before fully downloaded
        if !options.stripMetadata, let metadata = try? await asset.load(.metadata) {
            writer.metadata = metadata
        }

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: targetBitrate,
            AVVideoMaxKeyFrameIntervalDurationKey: 2.0,
            AVVideoAllowFrameReorderingKey: true,
            AVVideoExpectedSourceFrameRateKey: Int(outFPS.rounded()),
        ]
        if !options.useHEVC {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: options.useHEVC ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: outWidth,
            AVVideoHeightKey: outHeight,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else { throw OptError.failed("Cannot write video") }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: outChannels,
                AVEncoderBitRateKey: outChannels > 1 ? options.audioBitrate : options.audioBitrate / 2,
                AVChannelLayoutKey: Self.channelLayoutData(channels: outChannels),
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        guard reader.startReading() else {
            throw OptError.failed(reader.error?.localizedDescription ?? "Could not read the file")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw OptError.failed(writer.error?.localizedDescription ?? "Could not create the output")
        }
        writer.startSession(atSourceTime: .zero)

        let totalSeconds = max(duration.seconds, 0.001)

        // --- Pump both tracks ---
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                await Self.pump(input: videoInput, output: videoOutput, queueLabel: "video") { pts in
                    if self?.isCancelled == true { return false }
                    progress(min(1, max(0, pts / totalSeconds)))
                    return true
                }
            }
            if let audioInput, let audioOutput {
                group.addTask { [weak self] in
                    await Self.pump(input: audioInput, output: audioOutput, queueLabel: "audio") { _ in
                        self?.isCancelled != true
                    }
                }
            }
            await group.waitForAll()
        }

        if isCancelled {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: output)
            throw OptError.cancelled
        }

        if reader.status == .failed {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: output)
            throw OptError.failed(reader.error?.localizedDescription ?? "Read failed")
        }

        await writer.finishWriting()

        if writer.status != .completed {
            try? FileManager.default.removeItem(at: output)
            throw OptError.failed(writer.error?.localizedDescription ?? "Write failed")
        }
        progress(1)
    }

    /// Drives one writer input from one reader output. `onSample` returns false to stop early.
    private static func pump(input: AVAssetWriterInput,
                             output: AVAssetReaderOutput,
                             queueLabel: String,
                             onSample: @escaping (Double) -> Bool) async {
        let queue = DispatchQueue(label: "dev.oknice.shrinkray.\(queueLabel)")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var finished = false
            input.requestMediaDataWhenReady(on: queue) {
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer() else {
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                    let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                    if !onSample(pts.isFinite ? pts : 0) || !input.append(sample) {
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                }
            }
        }
    }

    private static func channelCount(of track: AVAssetTrack) async -> Int {
        guard let descriptions = try? await track.load(.formatDescriptions) else { return 2 }
        for description in descriptions {
            if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description) {
                return Int(asbd.pointee.mChannelsPerFrame)
            }
        }
        return 2
    }

    private static func channelLayoutData(channels: Int) -> Data {
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = channels > 1 ? kAudioChannelLayoutTag_Stereo : kAudioChannelLayoutTag_Mono
        return Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
    }
}
