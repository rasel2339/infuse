import XCTest
import CoreVideo
@testable import Reel

final class BlackBarsTests: XCTestCase {
    /// An 8-bit 420v frame: black (16) with a bright picture in `picture` (pixels, top-left origin).
    private func frame(width: Int, height: Int, picture: CGRect, tenBit: Bool = false) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let format = tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        CVPixelBufferCreate(nil, width, height, format, nil, &pb)
        let buffer = pb!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!
        let bpr = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<height {
            for x in 0..<width {
                let lit = picture.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5))
                let v8 = lit ? 120 + (x * 7 + y * 3) % 100 : 16 + (x + y) % 3   // noisy black
                if tenBit {
                    base.storeBytes(of: UInt16(v8 << 2) << 6, toByteOffset: y * bpr + x * 2, as: UInt16.self)
                } else {
                    base.storeBytes(of: UInt8(v8), toByteOffset: y * bpr + x, as: UInt8.self)
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    func testFindsLetterboxInsideA16by9Frame() throws {
        // 2.40:1 picture inside 1920×1080: 800 lines tall, bars of 140 lines.
        let r = try XCTUnwrap(BlackBars.content(of: frame(width: 480, height: 270, picture: CGRect(x: 0, y: 35, width: 480, height: 200))))
        XCTAssertEqual(r.minY, 35.0 / 270, accuracy: 0.01)
        XCTAssertEqual(r.height, 200.0 / 270, accuracy: 0.01)
        XCTAssertEqual(r.width, 1, accuracy: 0.03)
    }

    func testTenBitAndPillarbox() throws {
        let r = try XCTUnwrap(BlackBars.content(of: frame(width: 480, height: 270, picture: CGRect(x: 60, y: 0, width: 360, height: 270), tenBit: true)))
        XCTAssertEqual(r.minX, 60.0 / 480, accuracy: 0.01)
        XCTAssertEqual(r.width, 360.0 / 480, accuracy: 0.01)
    }

    func testDarkFrameTellsNothing() {
        XCTAssertNil(BlackBars.content(of: frame(width: 320, height: 180, picture: CGRect(x: 150, y: 80, width: 20, height: 20))))
    }

    func testCombineTakesEverythingAnyFrameShowedAndIgnoresSlivers() {
        let a = CGRect(x: 0, y: 0.13, width: 1, height: 0.70)
        let b = CGRect(x: 0.005, y: 0.12, width: 0.99, height: 0.74)
        let c = BlackBars.combine([a, b])
        XCTAssertEqual(c.minX, 0)
        XCTAssertEqual(c.width, 1)
        XCTAssertEqual(c.minY, 0.12, accuracy: 0.0001)
        XCTAssertEqual(c.maxY, 0.86, accuracy: 0.0001)
    }

    func testZoomedFrameOnA32by9Screen() {
        let screen = CGRect(x: 0, y: 0, width: 5120, height: 1440)
        let video = CGSize(width: 1920, height: 1080)
        // 2.40:1 picture (800 of 1080 lines) — it should fill the full height.
        let area = CGRect(x: 0, y: 140.0 / 1080, width: 1, height: 800.0 / 1080)
        let f = BlackBars.videoFrame(in: screen, videoSize: video, content: area)
        let scale = 1440.0 / 800
        XCTAssertEqual(f.height, 1080 * scale, accuracy: 0.5)
        XCTAssertEqual(f.width, 1920 * scale, accuracy: 0.5)          // shape kept: not stretched
        XCTAssertEqual(f.midX, 2560, accuracy: 0.5)
        XCTAssertEqual(f.minY, -140 * scale, accuracy: 0.5)            // bottom bar below the screen
        XCTAssertEqual(f.maxY, 1440 + 140 * scale, accuracy: 0.5)      // top bar above it
        // Nothing found = plain fit.
        let fit = BlackBars.videoFrame(in: screen, videoSize: video, content: BlackBars.full)
        XCTAssertEqual(fit, CGRect(x: 1280, y: 0, width: 2560, height: 1440))
    }
}
