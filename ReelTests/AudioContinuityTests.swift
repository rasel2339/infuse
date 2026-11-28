import XCTest
import AudioToolbox
import CoreMedia
@testable import Reel

final class AudioContinuityTests: XCTestCase {
    private func ms(_ v: Int64) -> CMTime { CMTime(value: v, timescale: 1000) }

    /// Matroska rounds 46.44 ms HE-AAC packets to whole milliseconds; the chain must stay gapless.
    func testRoundedMatroskaTimestampsStayContiguous() {
        let packet = CMTime(value: 2048, timescale: 44100)
        var expected = CMTime.invalid
        var starts: [CMTime] = []
        for stamp: Int64 in [0, 47, 93, 140, 186, 233, 279, 325] {
            let start = AudioContinuity.start(for: ms(stamp), expected: expected)
            starts.append(start)
            expected = CMTimeAdd(start, packet)
        }
        for (i, s) in starts.enumerated() {
            XCTAssertEqual(s, CMTimeMultiply(packet, multiplier: Int32(i)), "packet \(i) should start exactly where \(i - 1) ended")
        }
    }

    func testRealJumpsAreKept() {
        let expected = ms(1000)
        XCTAssertEqual(AudioContinuity.start(for: ms(1100), expected: expected), ms(1100))   // 100 ms gap
        XCTAssertEqual(AudioContinuity.start(for: ms(900), expected: expected), ms(900))     // 100 ms back
        XCTAssertEqual(AudioContinuity.start(for: ms(1020), expected: expected), expected)   // rounding
        XCTAssertEqual(AudioContinuity.start(for: ms(500), expected: .invalid), ms(500))     // first packet
    }

    // MARK: HE-AAC format

    private func layer(_ asc: [UInt8]) throws -> AudioStreamBasicDescription {
        let cookie = AACConfig.esds(audioSpecificConfig: asc)
        var base = AudioStreamBasicDescription()
        base.mFormatID = kAudioFormatMPEG4AAC
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = cookie.withUnsafeBytes {
            AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, UInt32($0.count), $0.baseAddress, &size, &base)
        }
        XCTAssertEqual(status, noErr)
        return try XCTUnwrap(AudioFormatFactory.richestAACLayer(cookie: cookie, base: base))
    }

    /// Explicitly signalled HE-AAC (SBR) stereo, 22.05 kHz core → 44.1 kHz: decodes 2048 frames at 44.1 kHz.
    func testHEAACUsesFullRateLayer() throws {
        let asbd = try layer([0x2B, 0x92, 0x08, 0x00])
        XCTAssertEqual(asbd.mFormatID, kAudioFormatMPEG4AAC_HE)
        XCTAssertEqual(asbd.mSampleRate, 44100)
        XCTAssertEqual(asbd.mFramesPerPacket, 2048)
    }

    func testPlainAACIsUnchanged() throws {
        let asbd = try layer([0x12, 0x10])   // AAC-LC, 44.1 kHz, stereo
        XCTAssertEqual(asbd.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(asbd.mSampleRate, 44100)
        XCTAssertEqual(asbd.mFramesPerPacket, 1024)
    }
}
