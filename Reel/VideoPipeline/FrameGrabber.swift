import AppKit
import CoreImage
import CoreVideo
import CFFmpeg

/// Decodes single frames from the file on its own (separate from playback): small pictures for
/// the seek-bar preview and full-size screenshots.
final class FrameGrabber: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Reel.FrameGrabber", qos: .userInitiated)
    private let url: URL
    private let streamIndex: Int
    private let details: VideoDetails
    // Opened lazily on `queue`.
    private var file: MediaFile?
    private var decoder: VideoDecoder?
    private var factory: PixelBufferFactory?
    private var failed = false

    static let context = CIContext(options: [.cacheIntermediates: false])

    init(url: URL, streamIndex: Int, details: VideoDetails) {
        self.url = url
        self.streamIndex = streamIndex
        self.details = details
    }

    /// The frame at `seconds`. `exact` decodes forward from the keyframe to that very frame
    /// (screenshots); otherwise the keyframe before it is enough (previews).
    func pixelBuffer(at seconds: Double, exact: Bool) async -> CVPixelBuffer? {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: self.grab(seconds, exact: exact)) }
        }
    }

    /// A small picture `width` points wide (SDR) for the seek-bar preview.
    func thumbnail(at seconds: Double, width: CGFloat) async -> CGImage? {
        guard let buffer = await pixelBuffer(at: seconds, exact: false) else { return nil }
        var image = CIImage(cvPixelBuffer: buffer)
        let scale = width / image.extent.width
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale * aspectCorrection))
        return Self.context.createCGImage(image, from: image.extent)
    }

    /// Non-square pixels (anamorphic DVDs) are stretched to their display shape.
    private var aspectCorrection: CGFloat {
        guard let sar = details.sampleAspectRatio, sar > 0 else { return 1 }
        return 1 / sar
    }

    private func open() -> Bool {
        if decoder != nil { return true }
        if failed { return false }
        guard let f = try? MediaFile(url: url), let st = f.stream(at: streamIndex),
              let d = try? VideoDecoder(stream: st) else { failed = true; return false }
        for i in 0..<Int(f.formatContext.pointee.nb_streams) where i != streamIndex {
            f.formatContext.pointee.streams[i]!.pointee.discard = AVDISCARD_ALL
        }
        file = f
        decoder = d
        factory = PixelBufferFactory(details: details)
        return true
    }

    private func grab(_ seconds: Double, exact: Bool) -> CVPixelBuffer? {
        guard open(), let file, let decoder, let factory, let st = file.stream(at: streamIndex) else { return nil }
        let ctx = file.formatContext
        let ts = Int64(max(0, seconds) * Double(AV_TIME_BASE)) + file.startTime
        if avformat_seek_file(ctx, -1, Int64.min, ts, ts, 0) < 0 {
            _ = av_seek_frame(ctx, -1, ts, AVSEEK_FLAG_BACKWARD)
        }
        decoder.flush()
        let tb = av_q2d(st.pointee.time_base)
        let start = Double(file.startTime) / Double(AV_TIME_BASE)
        guard let raw = av_packet_alloc() else { return nil }
        defer { var p: UnsafeMutablePointer<AVPacket>? = raw; av_packet_free(&p) }
        var result: CVPixelBuffer?
        var done = false
        var reads = 0
        while !done, reads < (exact ? 1500 : 300), av_read_frame(ctx, raw) >= 0 {
            reads += 1
            guard Int(raw.pointee.stream_index) == streamIndex,
                  let packet = Packet(moving: raw, generation: 0) else { av_packet_unref(raw); continue }
            decoder.decode(packet) { frame in
                guard !done else { return }
                let pts = frame.pointee.best_effort_timestamp
                let t = pts == ffNoPTS ? seconds : Double(pts) * tb - start
                if let buffer = factory.taggedPixelBuffer(for: frame) {
                    // Copy out of the decoder's pool when it isn't a VideoToolbox frame we own.
                    result = buffer
                }
                if !exact || t >= seconds - 0.02 { done = true }
            }
        }
        return result
    }

    // MARK: Screenshots

    /// Saves the frame at `seconds` to `folder`: HEIC with HDR kept for HDR video, PNG otherwise.
    /// Returns the file it wrote.
    func screenshot(at seconds: Double, name: String, folder: URL) async throws -> URL {
        guard let buffer = await pixelBuffer(at: seconds, exact: true) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "Couldn't read that frame."])
        }
        var image = CIImage(cvPixelBuffer: buffer)
        if aspectCorrection != 1 { image = image.transformed(by: CGAffineTransform(scaleX: 1, y: aspectCorrection)) }
        let transfer = CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) as? String
        let isHDR = transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
            || transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
        let stamp = Formatting.time(seconds).replacingOccurrences(of: ":", with: ".")
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        var url = folder.appendingPathComponent("\(safe) \(stamp).\(isHDR ? "heic" : "png")")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(safe) \(stamp) \(n).\(isHDR ? "heic" : "png")")
            n += 1
        }
        if isHDR, let space = CGColorSpace(name: CGColorSpace.itur_2100_PQ) {
            try Self.context.writeHEIF10Representation(of: image, to: url, colorSpace: space, options: [:])
        } else {
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            try Self.context.writePNGRepresentation(of: image, to: url, format: .RGBA8, colorSpace: space, options: [:])
        }
        return url
    }
}
