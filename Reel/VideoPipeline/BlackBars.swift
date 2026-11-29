import Foundation
import CoreGraphics
import CoreVideo
import CFFmpeg

/// Finds black bars that are part of the video itself (a 2.39:1 film stored in a 16:9 frame,
/// a 4:3 show inside a 16:9 frame) so "Zoom to Fill" can cut exactly those off and nothing else.
enum BlackBars {
    /// The picture area inside a frame, in 0…1 fractions of the frame with the origin at the
    /// top-left. `full` means no bars.
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)

    // MARK: Looking at one frame

    /// A luma plane: 8-bit, or 16-bit samples where `shift` brings the value down to 8 bits.
    struct LumaPlane {
        let base: UnsafeRawPointer
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let bytesPerSample: Int   // 1 or 2
        let shift: Int            // right shift that turns a 16-bit sample into 0…255

        func value(x: Int, y: Int) -> Int {
            let row = base + y * bytesPerRow
            if bytesPerSample == 1 { return Int(row.load(fromByteOffset: x, as: UInt8.self)) }
            return Int(row.loadUnaligned(fromByteOffset: x * 2, as: UInt16.self)) >> shift
        }
    }

    /// Brightest a "black" bar pixel may be, on a 0…255 scale (video-range black is 16;
    /// compression noise adds a little).
    static let blackLevel = 34

    /// The picture area in this frame, or nil when the frame is too dark to tell (a night scene
    /// or a fade looks just like bars).
    static func content(of plane: LumaPlane) -> CGRect? {
        let w = plane.width, h = plane.height
        guard w >= 16, h >= 16 else { return nil }
        let columns = stride(from: w / 64, to: w - w / 64, by: max(1, w / 96)).map { $0 }
        let rows = stride(from: h / 64, to: h - h / 64, by: max(1, h / 96)).map { $0 }

        // A line counts as picture once more than 2% of its samples are brighter than black.
        func rowHasPicture(_ y: Int) -> Bool {
            let bright = columns.reduce(0) { $0 + (plane.value(x: $1, y: y) > blackLevel ? 1 : 0) }
            return bright * 50 > columns.count
        }
        func columnHasPicture(_ x: Int) -> Bool {
            let bright = rows.reduce(0) { $0 + (plane.value(x: x, y: $1) > blackLevel ? 1 : 0) }
            return bright * 50 > rows.count
        }

        guard let top = (0..<h).first(where: rowHasPicture),
              let bottom = (0..<h).reversed().first(where: rowHasPicture),
              let left = (0..<w).first(where: columnHasPicture),
              let right = (0..<w).reversed().first(where: columnHasPicture) else { return nil }
        let rect = CGRect(x: Double(left) / Double(w), y: Double(top) / Double(h),
                          width: Double(right - left + 1) / Double(w), height: Double(bottom - top + 1) / Double(h))
        // Mostly dark: can't tell bars from the scene.
        guard rect.width > 0.3, rect.height > 0.3 else { return nil }
        return rect
    }

    /// Combines what several frames showed: the picture is everything any frame lit up. Bars
    /// thinner than 1% are ignored (a few dark lines aren't worth zooming for).
    static func combine(_ rects: [CGRect]) -> CGRect {
        guard var u = rects.first else { return full }
        for r in rects.dropFirst() { u = u.union(r) }
        var top = u.minY, bottom = 1 - u.maxY, left = u.minX, right = 1 - u.maxX
        if top < 0.01 { top = 0 }
        if bottom < 0.01 { bottom = 0 }
        if left < 0.01 { left = 0 }
        if right < 0.01 { right = 0 }
        return CGRect(x: left, y: top, width: 1 - left - right, height: 1 - top - bottom)
    }

    // MARK: Looking through a file

    /// Decodes a frame at several points through the film and works out where the picture is.
    /// Returns nil if the frames couldn't be read or were all too dark. Slow-ish (≈1 s): call off
    /// the main thread.
    static func detect(url: URL, streamIndex: Int, duration: Double, samples: Int = 8) -> CGRect? {
        guard let file = try? MediaFile(url: url), let stream = file.stream(at: streamIndex),
              let decoder = try? VideoDecoder(stream: stream) else { return nil }
        let ctx = file.formatContext
        // Only read the video stream.
        for i in 0..<Int(ctx.pointee.nb_streams) where i != streamIndex {
            ctx.pointee.streams[i]!.pointee.discard = AVDISCARD_ALL
        }
        let length = duration > 0 ? duration : 600
        var found: [CGRect] = []
        guard let raw = av_packet_alloc() else { return nil }
        defer { var p: UnsafeMutablePointer<AVPacket>? = raw; av_packet_free(&p) }

        for n in 0..<samples {
            let seconds = length * (0.08 + 0.84 * Double(n) / Double(max(1, samples - 1)))
            let ts = Int64(seconds * Double(AV_TIME_BASE)) + file.startTime
            if avformat_seek_file(ctx, -1, Int64.min, ts, ts, 0) < 0 {
                _ = av_seek_frame(ctx, -1, ts, AVSEEK_FLAG_BACKWARD)
            }
            decoder.flush()
            var rect: CGRect?
            var got = false
            var reads = 0
            while !got, reads < 300, av_read_frame(ctx, raw) >= 0 {
                reads += 1
                guard Int(raw.pointee.stream_index) == streamIndex,
                      let packet = Packet(moving: raw, generation: 0) else { av_packet_unref(raw); continue }
                decoder.decode(packet) { frame in
                    guard !got else { return }
                    got = true
                    rect = content(of: frame)
                }
            }
            if let rect { found.append(rect) }
        }
        guard found.count >= 2 else { return nil }
        return combine(found)
    }

    /// The picture area of a decoded FFmpeg frame (VideoToolbox or software).
    private static func content(of frame: UnsafeMutablePointer<AVFrame>) -> CGRect? {
        let f = frame.pointee
        if f.format == AV_PIX_FMT_VIDEOTOOLBOX.rawValue, let opaque = f.data.3 {
            let buffer = Unmanaged<CVPixelBuffer>.fromOpaque(UnsafeRawPointer(opaque)).takeUnretainedValue()
            return content(of: buffer)
        }
        guard let data = f.data.0, f.linesize.0 > 0,
              let desc = av_pix_fmt_desc_get(AVPixelFormat(rawValue: f.format)),
              desc.pointee.flags & UInt64(AV_PIX_FMT_FLAG_RGB) == 0 else { return nil }
        let depth = Int(desc.pointee.comp.0.depth)
        let plane = LumaPlane(base: UnsafeRawPointer(data), width: Int(f.width), height: Int(f.height),
                              bytesPerRow: Int(f.linesize.0), bytesPerSample: depth > 8 ? 2 : 1,
                              shift: max(0, depth - 8))
        return content(of: plane)
    }

    static func content(of buffer: CVPixelBuffer) -> CGRect? {
        guard CVPixelBufferIsPlanar(buffer) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        // 10/12/16-bit biplanar formats keep the value in the high bits of each 16-bit sample.
        let wide = bytesPerRow >= width * 2
        let plane = LumaPlane(base: UnsafeRawPointer(base), width: width,
                              height: CVPixelBufferGetHeightOfPlane(buffer, 0), bytesPerRow: bytesPerRow,
                              bytesPerSample: wide ? 2 : 1, shift: wide ? 8 : 0)
        return content(of: plane)
    }

    // MARK: Placing the picture

    /// Where to put the video layer so the picture area (`content`, see above) fits the view
    /// as large as it can without cutting any of it off; the bars then fall outside the view.
    /// - Parameter bounds: the view, in AppKit coordinates (origin bottom-left).
    static func videoFrame(in bounds: CGRect, videoSize: CGSize, content: CGRect) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0, content.width > 0, content.height > 0 else { return bounds }
        let pictureSize = CGSize(width: videoSize.width * content.width, height: videoSize.height * content.height)
        let scale = min(bounds.width / pictureSize.width, bounds.height / pictureSize.height)
        let picture = CGRect(x: bounds.midX - pictureSize.width * scale / 2, y: bounds.midY - pictureSize.height * scale / 2,
                             width: pictureSize.width * scale, height: pictureSize.height * scale)
        let w = videoSize.width * scale, h = videoSize.height * scale
        // content.y is measured from the top; AppKit's y goes up.
        return CGRect(x: picture.minX - content.minX * w, y: picture.maxY + content.minY * h - h, width: w, height: h)
    }

    /// The shape of the picture once the bars are cut off (subtitles are fitted to it).
    static func pictureSize(videoSize: CGSize, content: CGRect) -> CGSize {
        CGSize(width: videoSize.width * content.width, height: videoSize.height * content.height)
    }
}
