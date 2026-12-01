import Foundation

/// Sound boost choices for films mixed too quiet, too loud, or with dialogue buried in effects.
enum SoundEnhancement: String, CaseIterable, Identifiable, Sendable {
    case off, dialogue, night, louder
    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Off"
        case .dialogue: "Clear Dialogue"
        case .night: "Night Mode"
        case .louder: "Louder"
        }
    }

    var explanation: String {
        switch self {
        case .off: "The sound as mixed."
        case .dialogue: "Raises the voices (the centre channel) over music and effects."
        case .night: "Quiet parts louder, explosions softer, so you don't keep reaching for the volume."
        case .louder: "Up to twice as loud, without distortion, for quiet releases."
        }
    }
}

/// Applies a `SoundEnhancement` to interleaved Float32 PCM (any channel layout, same layout out).
final class AudioEnhancer {
    let mode: SoundEnhancement
    private var envelope: Float = 0          // compressor level follower (linear)
    private var limiterGain: Float = 1

    init(mode: SoundEnhancement) { self.mode = mode }

    func reset() {
        envelope = 0
        limiterGain = 1
    }

    func process(_ input: [Float], speakers: [Speaker], sampleRate: Int) -> [Float] {
        let channels = speakers.count
        guard mode != .off, channels > 0, !input.isEmpty else { return input }
        var s = input
        let frames = s.count / channels
        switch mode {
        case .off:
            return input
        case .dialogue:
            if let c = speakers.firstIndex(of: .center) {
                // +6 dB voices, −2 dB everything else.
                for f in 0..<frames {
                    let base = f * channels
                    for ch in 0..<channels { s[base + ch] *= ch == c ? 2.0 : 0.8 }
                }
            } else if channels == 2 {
                // Stereo: lift what's common to both sides (where voices sit).
                for f in 0..<frames {
                    let l = s[f * 2], r = s[f * 2 + 1]
                    let mid = (l + r) * 0.5 * 1.7, side = (l - r) * 0.5 * 0.85
                    s[f * 2] = mid + side
                    s[f * 2 + 1] = mid - side
                }
            }
            limit(&s, channels: channels, frames: frames, sampleRate: sampleRate)
        case .night:
            compress(&s, channels: channels, frames: frames, sampleRate: sampleRate,
                     threshold: 0.063 /* −24 dBFS */, ratio: 4, makeup: 2.8 /* +9 dB */)
            limit(&s, channels: channels, frames: frames, sampleRate: sampleRate)
        case .louder:
            for i in s.indices { s[i] *= 2 }   // +6 dB
            limit(&s, channels: channels, frames: frames, sampleRate: sampleRate)
        }
        return s
    }

    /// Feed-forward compressor on the loudest channel, 5 ms attack, 250 ms release.
    private func compress(_ s: inout [Float], channels: Int, frames: Int, sampleRate: Int,
                          threshold: Float, ratio: Float, makeup: Float) {
        let attack = Float(exp(-1 / (0.005 * Double(sampleRate))))
        let release = Float(exp(-1 / (0.25 * Double(sampleRate))))
        for f in 0..<frames {
            let base = f * channels
            var peak: Float = 0
            for ch in 0..<channels { peak = max(peak, abs(s[base + ch])) }
            let coeff = peak > envelope ? attack : release
            envelope = coeff * envelope + (1 - coeff) * peak
            var gain = makeup
            if envelope > threshold {
                // Above the threshold, the level only rises 1/ratio as fast.
                let over = envelope / threshold
                gain *= pow(over, 1 / ratio - 1)
            }
            for ch in 0..<channels { s[base + ch] *= gain }
        }
    }

    /// Keeps peaks under −1 dBFS: instant attack, 100 ms release.
    private func limit(_ s: inout [Float], channels: Int, frames: Int, sampleRate: Int) {
        let ceiling: Float = 0.89
        let release = Float(exp(-1 / (0.1 * Double(sampleRate))))
        for f in 0..<frames {
            let base = f * channels
            var peak: Float = 0
            for ch in 0..<channels { peak = max(peak, abs(s[base + ch])) }
            let needed: Float = peak * limiterGain > ceiling ? ceiling / peak : 1
            limiterGain = needed < limiterGain ? needed : release * limiterGain + (1 - release) * min(1, needed)
            for ch in 0..<channels { s[base + ch] = max(-1, min(1, s[base + ch] * limiterGain)) }
        }
    }
}
