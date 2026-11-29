import Foundation

/// The little tags shown under the title while a video plays: "1080p", "DD+ 5.1", "Dual Audio",
/// "H.264", "WEB", "Netflix". Picture and sound come from the file itself; source and streaming
/// service come from the release name.
enum ReleaseBadges {
    static func badges(fileName: String, info: MediaInfo?) -> [String] {
        let tokens = tokens(fileName)
        var result: [String] = []
        let video = info?.primaryVideo
        if let v = video?.video {
            if let res = Formatting.resolutionClass(width: v.width, height: v.height) { result.append(res) }
            if let hdr = v.hdr.badge { result.append(hdr) }
        }
        if let audio = info?.primaryAudio { result.append(audioBadge(audio)) }
        if info?.audioStreams.contains(where: { $0.audio?.isAtmos == true }) == true { result.append("Atmos") }
        if info?.audioStreams.contains(where: { $0.audio?.isDTSX == true }) == true { result.append("DTS:X") }
        if let multi = multiAudio(info: info, tokens: tokens) { result.append(multi) }
        if let codec = video.flatMap({ videoCodec($0.codecName) }) { result.append(codec) }
        if let source = source(tokens) { result.append(source) }
        if let service = service(tokens) { result.append(service) }
        return result
    }

    /// Words of a release name, upper-cased: "Sigma.2026.1080p.NF.WEB-DL.DUAL" → SIGMA 2026 1080P NF WEB-DL DUAL.
    static func tokens(_ fileName: String) -> [String] {
        let base = (fileName as NSString).deletingPathExtension
        return base.uppercased()
            .components(separatedBy: CharacterSet(charactersIn: " ._[](){}+,"))
            .filter { !$0.isEmpty }
    }

    static func audioBadge(_ s: StreamInfo) -> String {
        let name: String
        switch s.codecName {
        case "eac3": name = "DD+"
        case "ac3": name = "DD"
        case "truehd": name = "TrueHD"
        case "dts": name = (s.profileName ?? "DTS").replacingOccurrences(of: " + DTS:X", with: "")
        case "aac": name = "AAC"
        case "opus": name = "Opus"
        case "flac": name = "FLAC"
        case "mp3": name = "MP3"
        default: name = s.codecDisplayName
        }
        guard let a = s.audio else { return name }
        let channels = a.channels == 2 ? "2.0" : a.channels == 1 ? "1.0" : a.channelsDescription
        return "\(name) \(channels)"
    }

    /// "Dual Audio" / "Multi Audio" from the audio tracks' languages, or the release name.
    static func multiAudio(info: MediaInfo?, tokens: [String]) -> String? {
        let languages = Set((info?.audioStreams ?? []).compactMap { $0.language?.lowercased() }
            .filter { !["und", "unk", "mis", "zxx", ""].contains($0) })
        if languages.count >= 3 || tokens.contains("MULTI") { return "Multi Audio" }
        if languages.count == 2 || tokens.contains("DUAL") || tokens.contains(where: { $0.hasPrefix("DUAL-") }) {
            return "Dual Audio"
        }
        return nil
    }

    static func videoCodec(_ codecName: String) -> String? {
        switch codecName {
        case "h264": "H.264"
        case "hevc": "H.265"
        case "av1": "AV1"
        case "vp9": "VP9"
        case "mpeg2video": "MPEG-2"
        case "vc1": "VC-1"
        case "mpeg4": "MPEG-4"
        default: nil
        }
    }

    static func source(_ tokens: [String]) -> String? {
        let joined = Set(tokens.flatMap { [$0] + $0.split(separator: "-").map(String.init) })
        func has(_ any: String...) -> Bool { any.contains { joined.contains($0) || tokens.contains($0) } }
        if has("REMUX") { return "Remux" }
        if has("BLURAY", "BLU-RAY", "BDRIP", "BRRIP", "BD") { return "Blu-ray" }
        if has("WEB-DL", "WEBDL", "WEBRIP", "WEB") { return "WEB" }
        if has("HDTC", "TC", "TELECINE") { return "HDTC" }
        if has("HDTS", "TS", "TELESYNC", "HDCAM", "CAM", "CAMRIP") { return "CAM" }
        if has("HDTV", "PDTV") { return "HDTV" }
        if has("DVDRIP", "DVD") { return "DVD" }
        if has("HQ-RIP", "HQRIP") { return "HQ Rip" }
        return nil
    }

    static func service(_ tokens: [String]) -> String? {
        let names: [(tags: [String], name: String)] = [
            (["NF", "NETFLIX"], "Netflix"),
            (["AMZN", "AMAZON"], "Prime Video"),
            (["DSNP", "DSNY", "DISNEY"], "Disney+"),
            (["ATVP", "ATV"], "Apple TV+"),
            (["HMAX", "MAX"], "Max"),
            (["HULU"], "Hulu"),
            (["PCOK"], "Peacock"),
            (["PMTP"], "Paramount+"),
            (["IT", "ITUNES"], "iTunes"),
            (["JHS", "JSTAR", "HS", "HOTSTAR", "JIOHOTSTAR"], "JioHotstar"),
            (["ZEE5", "ZEE"], "ZEE5"),
            (["SONYLIV", "SLIV"], "SonyLIV"),
            (["MX", "MXPLAYER"], "MX Player"),
            (["AHA"], "aha"),
            (["SUNNXT", "SUNNEXT"], "Sun NXT"),
            (["HC", "HOICHOI"], "hoichoi"),
            (["CHORKI"], "Chorki"),
            (["CR", "CRUNCHYROLL"], "Crunchyroll"),
        ]
        // Only look among the release tags (after the year / resolution), so a film called
        // "Max" isn't labelled as a Max release.
        let start = tokens.firstIndex { $0.range(of: #"^(19|20)\d\d$|^\d{3,4}P$"#, options: .regularExpression) != nil } ?? 0
        let tags = Set(tokens[start...])
        return names.first { $0.tags.contains(where: tags.contains) }?.name
    }
}
