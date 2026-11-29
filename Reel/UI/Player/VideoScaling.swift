import AVFoundation

/// How the picture fills the window: keep its shape with black bars, zoom to fill and crop the
/// edges, or stretch to the window's shape.
enum VideoScaling: String, CaseIterable, Identifiable {
    case fit, fill, stretch

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fit: "Fit"
        case .fill: "Fill (crop)"
        case .stretch: "Stretch"
        }
    }

    var explanation: String {
        switch self {
        case .fit: "Whole picture, black bars if the shapes differ"
        case .fill: "Fills the window, edges are cut off"
        case .stretch: "Fills the window, picture is squeezed or widened"
        }
    }

    var symbol: String {
        switch self {
        case .fit: "rectangle.arrowtriangle.2.inward"
        case .fill: "arrow.up.left.and.down.right.magnifyingglass"
        case .stretch: "arrow.left.and.right.square"
        }
    }

    var gravity: AVLayerVideoGravity {
        switch self {
        case .fit: .resizeAspect
        case .fill: .resizeAspectFill
        case .stretch: .resize
        }
    }

    /// The next one, for the Z key.
    var next: VideoScaling {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    /// The video size subtitles should be fitted to: the picture's own when it is letterboxed,
    /// otherwise none (subtitles use the whole window, so they're never cropped off).
    func subtitleVideoSize(_ videoSize: CGSize?) -> CGSize? {
        self == .fit ? videoSize : nil
    }
}
