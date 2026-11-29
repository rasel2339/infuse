import Foundation
import Security

/// Small wrapper around the login keychain for the OpenSubtitles API key and password.
enum Keychain {
    static let service = "app.reel.player.opensubtitles"

    static func string(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ value: String?, for account: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        guard let value, !value.isEmpty else {
            let status = SecItemDelete(base as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let update = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "Video player – OpenSubtitles"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

/// OpenSubtitles account details and where downloaded subtitles go.
@MainActor
enum SubtitleDownloads {
    private static let apiKeyAccount = "api-key"
    private static let passwordAccount = "password"
    private static let usernameKey = "opensubtitles.username"
    private static let languageKey = "opensubtitles.language"

    static var apiKey: String {
        get { Keychain.string(apiKeyAccount) ?? "" }
        set { Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: apiKeyAccount); session = nil }
    }
    static var username: String {
        get { UserDefaults.standard.string(forKey: usernameKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: usernameKey); session = nil }
    }
    static var password: String {
        get { Keychain.string(passwordAccount) ?? "" }
        set { Keychain.set(newValue, for: passwordAccount); session = nil }
    }
    /// ISO 639-1 code as OpenSubtitles writes it.
    static var language: String {
        get { UserDefaults.standard.string(forKey: languageKey) ?? defaultLanguage }
        set { UserDefaults.standard.set(newValue, forKey: languageKey) }
    }

    static var defaultLanguage: String {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return languages.contains { $0.code == code } ? code : "en"
    }

    /// Languages offered in the picker (codes as OpenSubtitles uses them).
    static let languages: [(code: String, name: String)] = [
        ("en", "English"), ("bn", "Bengali"), ("hi", "Hindi"), ("ur", "Urdu"), ("ta", "Tamil"), ("te", "Telugu"),
        ("ml", "Malayalam"), ("kn", "Kannada"), ("mr", "Marathi"), ("ar", "Arabic"), ("fa", "Persian"),
        ("tr", "Turkish"), ("id", "Indonesian"), ("ms", "Malay"), ("th", "Thai"), ("vi", "Vietnamese"),
        ("zh-cn", "Chinese (Simplified)"), ("zh-tw", "Chinese (Traditional)"), ("ja", "Japanese"), ("ko", "Korean"),
        ("es", "Spanish"), ("fr", "French"), ("de", "German"), ("it", "Italian"), ("pt-pt", "Portuguese"),
        ("pt-br", "Portuguese (Brazil)"), ("ru", "Russian"), ("pl", "Polish"), ("nl", "Dutch"), ("sv", "Swedish"),
    ]

    static func languageName(_ code: String) -> String {
        languages.first { $0.code == code.lowercased() }?.name ?? Formatting.language(code) ?? code
    }

    /// A logged-in client is reused for the rest of the app's run.
    private static var session: OpenSubtitlesClient?

    /// A client ready to use: logs in first when a username and password are set.
    static func client() async throws -> OpenSubtitlesClient {
        let key = apiKey
        guard !key.isEmpty else {
            throw OpenSubtitlesClient.APIError(status: 0, message: "Add your OpenSubtitles API key in Settings › Subtitle Downloads first.")
        }
        if let session { return session }
        var client = OpenSubtitlesClient(apiKey: key)
        let user = username, pass = password
        if !user.isEmpty, !pass.isEmpty {
            let login = try await client.login(username: user, password: pass)
            client.token = login.token
            client.host = login.host
        }
        session = client
        return client
    }

    // MARK: Saving

    /// Where to save: next to the video ("Movie.en.srt", then "Movie.en.2.srt" …) so it loads
    /// automatically next time, or the app's own folder when the video's folder is read-only.
    static func destination(for video: URL, language: String, fileExtension: String,
                            fileManager: FileManager = .default) -> URL {
        let ext = ExternalSubtitles.extensions.contains(fileExtension.lowercased()) ? fileExtension.lowercased() : "srt"
        let stem = video.deletingPathExtension().lastPathComponent
        let lang = fileLanguageTag(language)
        var dir = video.deletingLastPathComponent()
        if !fileManager.isWritableFile(atPath: dir.path) { dir = fallbackFolder }
        var n = 1
        while true {
            let name = n == 1 ? "\(stem).\(lang).\(ext)" : "\(stem).\(lang).\(n).\(ext)"
            let url = dir.appendingPathComponent(name)
            if !fileManager.fileExists(atPath: url.path) { return url }
            n += 1
        }
    }

    /// The language part of the file name, as a 3-letter code ("en" → "eng", "hi" → "hin"):
    /// a 2-letter "hi" would read as "hearing impaired" in a subtitle file name.
    nonisolated static func fileLanguageTag(_ code: String) -> String {
        let base = code.lowercased().split(separator: "-").first.map(String.init) ?? ""
        guard !base.isEmpty else { return "und" }
        return Locale.LanguageCode(base).identifier(.alpha3) ?? base
    }

    /// ~/Library/Application Support/Reel/Subtitles (also searched when a video opens).
    nonisolated static var fallbackFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Reel/Subtitles", isDirectory: true)
    }

    static func save(_ data: Data, for video: URL, language: String, fileName: String?) throws -> URL {
        let ext = (fileName as NSString?)?.pathExtension ?? "srt"
        let url = destination(for: video, language: language, fileExtension: ext)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }
}
