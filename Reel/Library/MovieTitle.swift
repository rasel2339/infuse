import Foundation

/// A readable title from a release-style file name:
///   "A.Talent.For.Murder.2026.2160p.AMZN.WEB-DL.DDP5.1.HDR.H.265-CHORTLE.mkv" → "A Talent For Murder", 2026
///   "Blade.Runner.2099.S01E06.Kill.The.Killers.1080p.AMZN.WEB-DL…mkv" → "Blade Runner 2099", S01E06 "Kill The Killers"
struct MovieTitle: Equatable {
    var name: String
    var year: Int?
    /// "S01E06" for TV episodes.
    var episode: String?
    var episodeName: String?

    /// "A Talent For Murder (2026)" / "Blade Runner 2099".
    var title: String {
        guard let year, episode == nil else { return name }
        return "\(name) (\(year))"
    }

    /// "S01E06 · Kill The Killers" for episodes, nil for films.
    var subtitle: String? {
        guard let episode else { return nil }
        guard let episodeName, !episodeName.isEmpty else { return episode }
        return "\(episode) · \(episodeName)"
    }

    init(name: String, year: Int? = nil, episode: String? = nil, episodeName: String? = nil) {
        self.name = name
        self.year = year
        self.episode = episode
        self.episodeName = episodeName
    }

    init(fileName: String) {
        var base = (fileName as NSString).deletingPathExtension
        if base.isEmpty { base = fileName }

        // Dots and underscores separate words in release names; keep a dot between digits ("5.1").
        let spaced = base
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"(?<!\d)\.|\.(?!\d)"#, with: " ", options: .regularExpression)

        var text = spaced
        var episode: String?
        var episodeName: String?
        if let r = text.range(of: #"\b[Ss](\d{1,2})[ ._-]?[Ee](\d{1,3})\b"#, options: .regularExpression) {
            let code = String(text[r]).uppercased().filter { $0.isLetter || $0.isNumber }
            let digits = code.split(whereSeparator: { $0.isLetter }).map { Int($0) ?? 0 }
            if digits.count == 2 { episode = String(format: "S%02dE%02d", digits[0], digits[1]) }
            episodeName = Self.cleaned(Self.beforeReleaseTags(String(text[r.upperBound...])))
            text = String(text[..<r.lowerBound])
        }

        // The year: the last plausible one before the release tags (not at the very start, so
        // "2012" or "1917" stay as names). Years after the current one are part of the name.
        var year: Int?
        let head = Self.beforeReleaseTags(text)
        let maxYear = Calendar.current.component(.year, from: Date()) + 1
        let pattern = try! NSRegularExpression(pattern: #"[\(\[]?\b(19[2-9]\d|20\d\d)\b[\)\]]?"#)
        let matches = pattern.matches(in: head, range: NSRange(head.startIndex..., in: head))
        var nameEnd = head.endIndex
        for m in matches.reversed() {
            guard let whole = Range(m.range, in: head), let yr = Range(m.range(at: 1), in: head),
                  let value = Int(head[yr]), value <= maxYear, whole.lowerBound > head.startIndex else { continue }
            year = value
            nameEnd = whole.lowerBound
            break
        }

        var name = Self.cleaned(String(head[..<nameEnd]))
        if name.isEmpty { name = Self.cleaned(base) }
        self.init(name: name, year: year, episode: episode, episodeName: episodeName?.isEmpty == true ? nil : episodeName)
    }

    /// Release tags that end the readable part (resolution, source, codec, audio …).
    private static let tagPattern = #"(?i)[\(\[]?\b(2160p|1440p|1080p|1080i|720p|576p|480p|4k|uhd|hdr10\+?|hdr|dv|dovi|sdr|10bit|8bit|web[ -]?dl|web[ -]?rip|webrip|web|bluray|blu[ -]?ray|bdrip|brrip|remux|dvdrip|hdrip|hdtc|hdts|hdcam|camrip|cam|telesync|ts|tc|screener|hq|predvd|x264|x265|h ?264|h ?265|hevc|avc|av1|xvid|divx|aac|ac3|eac3|ddp?\d?|dd\+|atmos|dts|truehd|flac|opus|amzn|nf|dsnp|hmax|atvp|hulu|proper|repack|extended|unrated|dual|multi|hindi|tamil|telugu|esub|esubs|hq-rip|6ch|2ch)\b"#

    private static func beforeReleaseTags(_ s: String) -> String {
        guard let r = s.range(of: tagPattern, options: .regularExpression) else { return s }
        return String(s[..<r.lowerBound])
    }

    private static func cleaned(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let junk = CharacterSet(charactersIn: " -–—_.,([{|")
        t = t.trimmingCharacters(in: junk)
        // Drop an unmatched trailing "(" or "[" group left behind by the cut.
        t = t.replacingOccurrences(of: #"\s*[\(\[]\s*$"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: junk)
    }
}
