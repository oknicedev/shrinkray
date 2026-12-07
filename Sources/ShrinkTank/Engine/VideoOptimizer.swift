import Foundation

/// Picks ffmpeg (x264/x265, best compression per byte) or Apple's hardware encoder,
/// and makes sure the result is actually worth keeping.
enum VideoOptimizer {
    static func optimize(_ input: URL, ctx: OptContext) async throws -> OptOutcome {
        let s = ctx.settings
        let ext = input.pathExtension.lowercased()
        let ffmpeg = Optimizer.tool(.ffmpeg)
        let ffprobe = ToolLocator.find("ffprobe")
        let needsFFmpeg = FileKind.ffmpegOnlyExtensions.contains(ext)

        var useFFmpeg: Bool
        switch s.videoEngine {
        case .auto: useFFmpeg = ffmpeg != nil && ffprobe != nil
        case .ffmpeg: useFFmpeg = true
        case .apple: useFFmpeg = needsFFmpeg
        }
        if useFFmpeg && (ffmpeg == nil || ffprobe == nil) {
            throw OptError.needsTool(.ffmpeg, needsFFmpeg
                ? ".\(ext) files need ffmpeg. Get it in Settings → Tools"
                : "ffmpeg is selected but not installed. Get it in Settings → Tools")
        }

        let out = ctx.temp("v.mp4")
        var engineNote = ""
        if useFFmpeg, let ffmpeg, let ffprobe {
            let info = try await probe(input, ffprobe: ffprobe, ctx: ctx)
            // Without zscale there's no proper HDR tone mapping in ffmpeg; Apple's compositor
            // does it well, so hand HDR clips over when we can.
            if info.isHDR && s.hdrToSDR && !hasZscale(ffmpeg), !needsFFmpeg {
                try await appleEncode(input, out, ctx: ctx)
                engineNote = "Apple encoder (HDR)"
            } else {
                try await ffmpegEncode(input, out, info: info, ffmpeg: ffmpeg, ctx: ctx)
                engineNote = s.videoCodec == .hevc ? "x265" : "x264"
            }
        } else {
            try await appleEncode(input, out, ctx: ctx)
            engineNote = "Apple encoder"
        }

        let before = FileHelper.size(input), after = FileHelper.size(out)
        guard after > 0 else { throw OptError.failed("The encoder produced an empty file") }
        // A container nobody can play (MKV, AVI…) is worth converting even if it doesn't shrink.
        let playable = ["mp4", "m4v", "mov"].contains(ext)
        if playable && Double(after) > Double(before) * 0.97 {
            return .alreadyOptimal("Already efficiently encoded. Re-encoding wouldn't help")
        }
        return .produced(out, ext: "mp4", note: engineNote)
    }

    // MARK: Apple

    private static func appleEncode(_ input: URL, _ output: URL, ctx: OptContext) async throws {
        let s = ctx.settings
        ctx.stage("Encoding with Apple silicon")
        let options = AppleTranscoder.Options(
            maxLongEdge: s.videoMaxEdge > 0 ? s.videoMaxEdge : nil,
            bitsPerPixel: s.videoQuality.bitsPerPixel,
            audioBitrate: s.videoQuality.audioBitrate,
            maxFrameRate: s.videoFPSCap > 0 ? s.videoFPSCap : nil,
            useHEVC: s.videoCodec == .hevc,
            stripMetadata: s.stripMetadata)
        let t = AppleTranscoder(token: ctx.token)
        try await t.run(input: input, output: output, options: options, progress: ctx.progress)
    }

    // MARK: ffmpeg

    struct ProbeInfo {
        var duration: Double = 0
        var fps: Double = 30
        var isHDR = false
        var audioCodec: String?
        var audioBitrate = 0
        var audioChannels = 0
        var hasAudio: Bool { audioCodec != nil }
    }

    static func probe(_ input: URL, ffprobe: URL, ctx: OptContext) async throws -> ProbeInfo {
        let r = try await Proc.run(ffprobe, ["-v", "error", "-show_streams", "-show_format", "-of", "json", input.path],
                                   token: ctx.token)
        guard r.ok, let json = try? JSONSerialization.jsonObject(with: Data(r.stdout.utf8)) as? [String: Any] else {
            throw OptError.failed("Couldn't read this video: \(r.lastError)")
        }
        var info = ProbeInfo()
        let streams = json["streams"] as? [[String: Any]] ?? []
        if let format = json["format"] as? [String: Any], let d = Double(format["duration"] as? String ?? "") {
            info.duration = d
        }
        guard let video = streams.first(where: { $0["codec_type"] as? String == "video"
                                                 && (($0["disposition"] as? [String: Any])?["attached_pic"] as? Int ?? 0) == 0 }) else {
            throw OptError.failed("No video track found")
        }
        if info.duration <= 0, let d = Double(video["duration"] as? String ?? "") { info.duration = d }
        if let rate = video["avg_frame_rate"] as? String ?? video["r_frame_rate"] as? String {
            let parts = rate.split(separator: "/").compactMap { Double($0) }
            if parts.count == 2, parts[1] > 0, parts[0] > 0 { info.fps = parts[0] / parts[1] }
        }
        let transfer = video["color_transfer"] as? String ?? ""
        info.isHDR = transfer == "smpte2084" || transfer == "arib-std-b67"
        if let audio = streams.first(where: { $0["codec_type"] as? String == "audio" }) {
            info.audioCodec = audio["codec_name"] as? String
            info.audioBitrate = Int(audio["bit_rate"] as? String ?? "") ?? 0
            info.audioChannels = audio["channels"] as? Int ?? 2
        }
        return info
    }

    private static func ffmpegEncode(_ input: URL, _ output: URL, info: ProbeInfo, ffmpeg: URL, ctx: OptContext) async throws {
        let s = ctx.settings
        var filters: [String] = []
        if info.isHDR && s.hdrToSDR && hasZscale(ffmpeg) {
            filters.append("zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv")
        }
        // Fit the long edge, keep the aspect ratio, and keep both sides even (yuv420p needs it).
        let m = s.videoMaxEdge > 0 ? s.videoMaxEdge : 100_000
        filters.append("scale=w='if(gte(iw,ih),trunc(min(iw,\(m))/2)*2,-2)':h='if(gte(iw,ih),-2,trunc(min(ih,\(m))/2)*2)':flags=lanczos")
        if s.videoFPSCap > 0 && info.fps > s.videoFPSCap + 0.5 {
            filters.append("fps=\(Int(s.videoFPSCap))")
        }
        filters.append("format=yuv420p")

        var args = ["-hide_banner", "-nostdin", "-y", "-i", input.path,
                    "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn",
                    "-vf", filters.joined(separator: ",")]
        if s.stripMetadata { args += ["-map_metadata", "-1", "-map_chapters", "-1"] }

        let bigFrame = s.videoMaxEdge == 0 || s.videoMaxEdge > 1920
        switch s.videoCodec {
        case .h264:
            args += ["-c:v", "libx264", "-preset", bigFrame ? "medium" : "slow", "-crf", "\(s.crf)",
                     "-profile:v", "high", "-tune", "film"]
        case .hevc:
            args += ["-c:v", "libx265", "-preset", "medium", "-crf", "\(s.crf)", "-tag:v", "hvc1",
                     "-x265-params", "log-level=error"]
        }
        if info.isHDR && s.hdrToSDR {
            args += ["-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709"]
        }

        if info.hasAudio {
            // Already-good AAC is copied untouched: no generation loss, no time spent.
            let target = s.videoQuality.audioBitrate
            if info.audioCodec == "aac" && info.audioChannels <= 2 && info.audioBitrate > 0 && info.audioBitrate <= target + 32_000 {
                args += ["-c:a", "copy"]
            } else {
                args += ["-c:a", hasEncoder(ffmpeg, "aac_at") ? "aac_at" : "aac",
                         "-b:a", "\(target / 1000)k", "-ac", "\(min(2, max(1, info.audioChannels)))"]
            }
        }
        args += ["-movflags", "+faststart", "-progress", "pipe:1", "-nostats", output.path]

        ctx.stage(s.videoCodec == .hevc ? "Encoding HEVC" : "Encoding H.264")
        let total = max(info.duration, 0.001)
        let r = try await Proc.run(ffmpeg, args, token: ctx.token, onStdoutLine: { line in
            // out_time_us=12345678 (out_time_ms is also microseconds, historically)
            if line.hasPrefix("out_time_us=") || line.hasPrefix("out_time_ms="),
               let us = Double(line.split(separator: "=").last ?? "") {
                ctx.progress(min(0.995, max(0, us / 1_000_000 / total)))
            }
        })
        guard r.ok else { throw OptError.failed("ffmpeg: \(r.lastError)") }
        ctx.progress(1)
    }

    // MARK: ffmpeg capabilities (cached per binary)

    private static let capsLock = NSLock()
    nonisolated(unsafe) private static var capsCache: [String: String] = [:]

    private static func caps(_ ffmpeg: URL, _ flag: String) -> String {
        let key = ffmpeg.path + flag
        capsLock.lock()
        if let hit = capsCache[key] { capsLock.unlock(); return hit }
        capsLock.unlock()
        let p = Process()
        p.executableURL = ffmpeg
        p.arguments = ["-hide_banner", flag]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        var text = ""
        if (try? p.run()) != nil {
            text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
        }
        capsLock.lock(); capsCache[key] = text; capsLock.unlock()
        return text
    }

    static func hasZscale(_ ffmpeg: URL) -> Bool { caps(ffmpeg, "-filters").contains(" zscale ") }
    static func hasEncoder(_ ffmpeg: URL, _ name: String) -> Bool { caps(ffmpeg, "-encoders").contains(" \(name) ") }
}
