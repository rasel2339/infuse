import SwiftUI

/// Video player › Settings… (⌘,), laid out like macOS System Settings: a sidebar of panes
/// with coloured icons, a search field, and grouped forms on the right.
struct SettingsView: View {
    @Bindable private var nav = SettingsNavigator.shared
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    private var results: [SettingsSearchItem] { SettingsSearchItem.matching(search) }

    var body: some View {
        NavigationSplitView {
            List(selection: $nav.selection) {
                ForEach(SettingsPane.groups, id: \.self) { group in
                    let panes = group.filter { $0.matches(search) }
                    if !panes.isEmpty {
                        Section {
                            ForEach(panes) { pane in
                                NavigationLink(value: pane) {
                                    Label { Text(pane.title) } icon: { SettingsIcon(pane: pane, size: 22) }
                                }
                            }
                        }
                    }
                }
                if !results.isEmpty {
                    Section("Settings") {
                        ForEach(results) { item in
                            Button { nav.pane = item.pane } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title).lineLimit(2)
                                        Text(item.pane.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon: { SettingsIcon(pane: item.pane, size: 22) }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !search.isEmpty && results.isEmpty && !SettingsPane.allCases.contains(where: { $0.matches(search) }) {
                    Text("No Results").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.top, 20)
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .top, spacing: 0) { searchField }
            .navigationSplitViewColumnWidth(230)
            .toolbar(removing: .sidebarToggle)
            .onChange(of: search) {
                // Like System Settings: show the first pane that matches.
                let first = SettingsPane.allCases.first { $0.matches(search) } ?? results.first?.pane
                if let first, !nav.pane.matches(search), !results.contains(where: { $0.pane == nav.pane }) {
                    nav.pane = first
                }
            }
        } detail: {
            nav.pane.content
                .navigationTitle(nav.pane.title)
        }
        .frame(width: 735, height: 560)
        .background {
            // ⌘F puts the cursor in the search field.
            Button("Search") { searchFocused = true }
                .keyboardShortcut("f")
                .hidden()
        }
    }

    /// A rounded search field at the top of the sidebar, as in System Settings.
    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $search)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onExitCommand { search = "" }
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }
}

/// One setting that search can find, and the pane it lives in.
struct SettingsSearchItem: Identifiable, Hashable {
    let title: String
    let pane: SettingsPane
    var extra: String = ""
    var id: String { pane.rawValue + "/" + title }

    static let all: [SettingsSearchItem] = [
        .init(title: "Sound mode", pane: .audio, extra: "spatial audio atmos passthrough stereo"),
        .init(title: "Output device", pane: .audio, extra: "headphones airpods speakers"),
        .init(title: "Virtual Surround room ambience", pane: .audio, extra: "reverb hrtf"),
        .init(title: "Remembered headphones", pane: .audio, extra: "forget airpods"),
        .init(title: "Subtitle size", pane: .subtitles, extra: "font bigger smaller text"),
        .init(title: "Subtitle background", pane: .subtitles, extra: "box shadow outline"),
        .init(title: "Raise subtitles from bottom", pane: .subtitles, extra: "position offset"),
        .init(title: "Reset subtitle style", pane: .subtitles, extra: "defaults"),
        .init(title: "Show subtitles automatically", pane: .subtitles, extra: "language english foreign always off"),
        .init(title: "Subtitle timing (G / H)", pane: .subtitles, extra: "delay sync offset early late"),
        .init(title: "Preferred audio language", pane: .audio, extra: "hindi english dual audio track language"),
        .init(title: "Sound boost: dialogue, night mode, louder", pane: .audio, extra: "volume boost compressor quiet loud voice"),
        .init(title: "Play the next episode automatically", pane: .controls, extra: "autoplay up next series tv skip intro"),
        .init(title: "OpenSubtitles API key", pane: .downloads, extra: "key consumer"),
        .init(title: "OpenSubtitles username and password", pane: .downloads, extra: "login account"),
        .init(title: "Preferred subtitle language", pane: .downloads, extra: "english hindi bengali"),
        .init(title: "Test connection", pane: .downloads),
        .init(title: "Swipe to go back or forward", pane: .controls, extra: "seek skip trackpad magic mouse gesture"),
        .init(title: "Seek step", pane: .controls, extra: "seconds swipe jump"),
        .init(title: "Scroll to change volume", pane: .controls, extra: "wheel louder quieter"),
        .init(title: "Click to play or pause", pane: .controls, extra: "mouse pause"),
        .init(title: "Zoom to Fill (remove black bars)", pane: .controls, extra: "zoom crop aspect ratio letterbox black bars ultrawide wide stretch 21:9 32:9"),
        .init(title: "Keyboard shortcuts", pane: .controls, extra: "arrow keys"),
        .init(title: "Show IMDb rating and release details", pane: .movieInfo, extra: "badges netflix 1080p dual audio genre"),
        .init(title: "OMDb API key", pane: .movieInfo, extra: "imdb key"),
        .init(title: "Version", pane: .about),
    ]

    /// Settings whose name or keywords contain every word of the query.
    static func matching(_ query: String) -> [SettingsSearchItem] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        return all.filter { item in
            let haystack = "\(item.title) \(item.extra)".lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }
}

/// The settings panes, in sidebar order.
enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    case audio, subtitles, downloads, movieInfo, controls, about

    var id: String { rawValue }

    static let groups: [[SettingsPane]] = [[.audio, .subtitles, .downloads], [.movieInfo, .controls], [.about]]

    var title: String {
        switch self {
        case .audio: "Sound"
        case .subtitles: "Subtitles"
        case .downloads: "Subtitle Downloads"
        case .movieInfo: "Movie Info"
        case .controls: "Controls"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .audio: "speaker.wave.3.fill"
        case .subtitles: "captions.bubble.fill"
        case .downloads: "arrow.down.circle.fill"
        case .movieInfo: "star.fill"
        case .controls: "hand.point.up.left.fill"
        case .about: "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .audio: .pink
        case .subtitles: .blue
        case .downloads: .green
        case .movieInfo: .orange
        case .controls: .indigo
        case .about: .gray
        }
    }

    var summary: String {
        switch self {
        case .audio: "Choose how surround sound is played on your headphones and speakers."
        case .subtitles: "Change the size, background and position of text subtitles."
        case .downloads: "Find and download subtitles from OpenSubtitles.com."
        case .movieInfo: "IMDb rating, genre and release details at the top of the player."
        case .controls: "Zoom to Fill, and trackpad, Magic Mouse, mouse and keyboard controls in the player."
        case .about: "Version and build information."
        }
    }

    /// Words a search can find this pane by.
    private var keywords: String {
        switch self {
        case .audio: "sound audio spatial atmos surround headphones speakers virtual output dolby"
        case .subtitles: "subtitles captions size background font text srt"
        case .downloads: "download opensubtitles api key account login language"
        case .movieInfo: "imdb rating stars omdb genre runtime badges netflix 1080p dual audio info"
        case .controls: "controls trackpad magic mouse swipe scroll volume click keyboard shortcuts seek picture zoom fill black bars letterbox ultrawide"
        case .about: "about version"
        }
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return title.localizedCaseInsensitiveContains(q) || keywords.localizedCaseInsensitiveContains(q)
    }

    @MainActor @ViewBuilder var content: some View {
        switch self {
        case .audio: AudioSettingsView()
        case .subtitles: SubtitleSettingsView()
        case .downloads: SubtitleDownloadSettingsView()
        case .movieInfo: MovieInfoSettingsView()
        case .controls: ControlsSettingsView()
        case .about: AboutSettingsView()
        }
    }
}

/// Which pane the Settings window shows; set before opening it to jump to a pane.
@MainActor
@Observable
final class SettingsNavigator {
    static let shared = SettingsNavigator()

    var pane: SettingsPane {
        didSet { UserDefaults.standard.set(pane.rawValue, forKey: "settings.pane") }
    }
    /// The sidebar's selection; never empty.
    var selection: SettingsPane? {
        get { pane }
        set { if let newValue { pane = newValue } }
    }

    private init() {
        pane = UserDefaults.standard.string(forKey: "settings.pane").flatMap(SettingsPane.init) ?? .audio
    }
}

/// Opens Settings, optionally at a given pane.
struct OpenSettingsButton<LabelView: View>: View {
    @Environment(\.openSettings) private var openSettings
    private let pane: SettingsPane?
    private let label: LabelView

    init(_ pane: SettingsPane? = nil, @ViewBuilder label: () -> LabelView) {
        self.pane = pane
        self.label = label()
    }

    var body: some View {
        Button {
            if let pane { SettingsNavigator.shared.pane = pane }
            openSettings()
        } label: { label }
    }
}

/// The white symbol on a coloured rounded square, as in System Settings.
struct SettingsIcon: View {
    let pane: SettingsPane
    var size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(pane.color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: pane.symbol)
                    .font(.system(size: size * 0.55, weight: .medium))
                    .foregroundStyle(.white)
            }
    }
}

/// The big icon, title and one-line summary at the top of a pane.
struct SettingsHeader: View {
    let pane: SettingsPane

    var body: some View {
        Section {
            VStack(spacing: 8) {
                SettingsIcon(pane: pane, size: 56)
                Text(pane.title).font(.title2.bold())
                Text(pane.summary)
                    .font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }
}

struct MovieInfoSettingsView: View {
    @Bindable private var settings = AppSettings.shared
    @State private var key = ""
    @State private var loaded = false
    @State private var check: String?

    var body: some View {
        Form {
            SettingsHeader(pane: .movieInfo)
            Section {
                Toggle("Show IMDb rating and release details", isOn: $settings.showMovieInfo)
            } footer: {
                Text("Shown under the title while the controls are visible: the IMDb rating, genre and running time, and tags such as 1080p, DD+ 5.1, Dual Audio, H.264, WEB and Netflix (read from the file and its name).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                SecureField("OMDb API key", text: $key)
                HStack {
                    Button("Save") { save() }
                    Button("Test") { Task { await test() } }.disabled(key.isEmpty)
                    if let check { Text(check).font(.caption).foregroundStyle(.secondary) }
                }
            } header: {
                Text("IMDb ratings")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ratings come from OMDb, which needs a free API key (1,000 look-ups a day; each film is looked up once and remembered). Ask for one at omdbapi.com, click the link in the e-mail to turn it on, and paste it here. It's kept in your keychain. Without a key the release tags still show.")
                    Link("Get a free OMDb key", destination: URL(string: "https://www.omdbapi.com/apikey.aspx")!)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            key = IMDbRatings.apiKey
        }
    }

    private func save() {
        IMDbRatings.apiKey = key
        check = "Saved."
    }

    private func test() async {
        save()
        check = "Checking…"
        do {
            let facts = try await OMDbClient(apiKey: key).lookup(.init(title: "Inception", year: 2010))
            check = facts?.rating.map { "Works: Inception is rated \($0) on IMDb." } ?? "Connected, but no rating came back."
        } catch {
            check = error.localizedDescription
        }
    }
}

struct AboutSettingsView: View {
    private var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
                    Text("Video player").font(.title2.bold())
                    Text("Version \(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section {
                LabeledContent("Video decoding", value: "Hardware (VideoToolbox)")
                LabeledContent("HDR", value: "HDR10, HLG, Dolby Vision")
                LabeledContent("Audio", value: "Apple Spatial Audio, Virtual Surround")
                LabeledContent("File reading", value: "FFmpeg")
            }
        }
        .formStyle(.grouped)
    }
}

struct SubtitleSettingsView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            SettingsHeader(pane: .subtitles)
            Section {
                LabeledContent("Size") {
                    HStack {
                        Slider(value: $settings.subtitleScale, in: 0.5...2.0, step: 0.05)
                        Text("\(Int((settings.subtitleScale * 100).rounded()))%")
                            .monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Picker("Background", selection: $settings.subtitleBackground) {
                    ForEach(AppSettings.SubtitleBackground.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Raise from bottom") {
                    HStack {
                        Slider(value: $settings.subtitleBottomOffset, in: 0...0.25, step: 0.01)
                        Text("\(Int((settings.subtitleBottomOffset * 100).rounded()))%")
                            .monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
            } footer: {
                Text("Applies to text subtitles (SRT, ASS, mov_text, WebVTT). Bitmap subtitles (PGS, VobSub) are shown as authored. Subtitles are drawn at SDR white above HDR and Dolby Vision video.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("Show subtitles", selection: $settings.subtitleMode) {
                    ForEach(LanguagePreferences.SubtitleMode.allCases) { Text($0.label).tag($0) }
                }
                Picker("Subtitle language", selection: $settings.preferredSubtitleLanguage) {
                    ForEach(SubtitleDownloads.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                .disabled(settings.subtitleMode == .automatic || settings.subtitleMode == .off)
            } header: {
                Text("Language")
            } footer: {
                Text("For films you haven't chosen subtitles for. “When the audio is in another language” shows them for a Tamil film but not an English one. Subtitles running early or late? Press G (earlier) or H (later) while watching; the fix is remembered for that file.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Reset to defaults") {
                    settings.subtitleScale = 1
                    settings.subtitleBackground = .none
                    settings.subtitleBottomOffset = 0
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct SubtitleDownloadSettingsView: View {
    var body: some View {
        Form {
            SettingsHeader(pane: .downloads)
            OpenSubtitlesSettings()
        }
        .formStyle(.grouped)
    }
}

/// OpenSubtitles.com account for "Download Subtitles…". The key and password live in the keychain.
private struct OpenSubtitlesSettings: View {
    @State private var apiKey = ""
    @State private var username = ""
    @State private var password = ""
    @State private var language = "en"
    @State private var loaded = false
    @State private var check: String?

    var body: some View {
        Section {
            SecureField("API key", text: $apiKey)
            TextField("Username (optional)", text: $username)
            SecureField("Password (optional)", text: $password)
            Picker("Preferred language", selection: $language) {
                ForEach(SubtitleDownloads.languages, id: \.code) { Text($0.name).tag($0.code) }
            }
            HStack {
                Button("Save") { save() }
                Button("Test Connection") { Task { await test() } }.disabled(apiKey.isEmpty)
                if let check { Text(check).font(.caption).foregroundStyle(.secondary) }
            }
        } header: {
            Text("OpenSubtitles.com account")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Every app needs its own free API key: sign up at opensubtitles.com, open your profile › API consumers, create one and paste its key here. Without logging in you get a few downloads a day; with a free account you get more. The key and password are kept in your keychain.")
                Link("Get an API key", destination: URL(string: "https://www.opensubtitles.com/en/consumers")!)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            apiKey = SubtitleDownloads.apiKey
            username = SubtitleDownloads.username
            password = SubtitleDownloads.password
            language = SubtitleDownloads.language
        }
        .onChange(of: language) { SubtitleDownloads.language = language }
    }

    private func save() {
        SubtitleDownloads.apiKey = apiKey
        SubtitleDownloads.username = username
        SubtitleDownloads.password = password
        check = "Saved."
    }

    private func test() async {
        save()
        check = "Checking…"
        do {
            let client = try await SubtitleDownloads.client()
            _ = try await client.search(.init(text: "big buck bunny", languages: ["en"]))
            check = client.token == nil ? "Connected (not logged in)." : "Connected and logged in."
        } catch {
            check = error.localizedDescription
        }
    }
}

struct ControlsSettingsView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            SettingsHeader(pane: .controls)
            Section {
                Toggle("Swipe left or right to go back or forward", isOn: $settings.swipeToSeek)
                Picker("Each step", selection: $settings.swipeSeekStep) {
                    ForEach(AppSettings.swipeSeekSteps, id: \.self) { s in
                        Text(s >= 60 ? "\(s / 60) min" : "\(s) seconds").tag(s)
                    }
                }
                .disabled(!settings.swipeToSeek)
                Toggle("Scroll up or down to change the volume", isOn: $settings.scrollForVolume)
            } header: {
                Text("Trackpad and Magic Mouse")
            } footer: {
                Text("Swipe with two fingers on a trackpad or one finger on a Magic Mouse. Swipe right to go forward, left to go back; a longer swipe jumps further. The seek bar shows where you'll land, and the jump happens when you lift your fingers. Scroll up for louder, down for quieter; a mouse wheel works too.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Zoom to Fill", isOn: $settings.zoomToFill)
            } header: {
                Text("Picture")
            } footer: {
                Text("Many films have black bars inside the video itself, so on a wide screen you see bars on every side. Zoom to Fill finds those bars and zooms until the picture fills the screen's height. Only the black bars are cut off, never the picture. Turn it on or off while watching with the button in the control bar, or press Z.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Play the next episode automatically", isOn: $settings.autoplayNextEpisode)
            } header: {
                Text("TV shows")
            } footer: {
                Text("Near the end of an episode, “Up Next” offers the next one from the same folder or your library; after the credits it starts by itself. To skip a series' intro, press [ where the intro starts and ] where it ends once — every episode of that series then shows a Skip Intro button.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Click the picture to play or pause", isOn: $settings.clickToPlayPause)
            } header: {
                Text("Mouse")
            } footer: {
                Text("Drag the picture to move the window; double-click for full screen. Space, or the button in the control bar, always plays and pauses.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Keyboard") {
                LabeledContent("← / →", value: "Back / forward 10 s")
                LabeledContent("⇧← / ⇧→", value: "Back / forward 60 s")
                LabeledContent("↑ / ↓", value: "Volume up / down")
                LabeledContent("Z", value: "Zoom to Fill on / off")
                LabeledContent("G / H", value: "Subtitles earlier / later (⇧ for 1 s)")
                LabeledContent(", / .", value: "Previous / next chapter")
                LabeledContent("N", value: "Next episode")
                LabeledContent("[ / ]", value: "Mark where a series' intro starts / ends")
                LabeledContent("P", value: "Screenshot to the Desktop")
                LabeledContent("B", value: "Sound boost: off / dialogue / night / louder")
            }
        }
        .formStyle(.grouped)
    }
}

struct AudioSettingsView: View {
    @Bindable private var settings = AppSettings.shared
    private let monitor = AudioOutputMonitor.shared

    var body: some View {
        Form {
            SettingsHeader(pane: .audio)
            Section {
                Picker("Sound", selection: $settings.audioMode) {
                    ForEach(AudioMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
                Text(settings.audioMode.explanation)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                Picker("Preferred audio language", selection: $settings.preferredAudioLanguage) {
                    Text("Automatic (the file's default)").tag("")
                    Divider()
                    ForEach(SubtitleDownloads.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
            } footer: {
                Text("Used for films you haven't picked a track for yet. Dual-audio releases then start in this language.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker("Sound boost", selection: $settings.soundEnhancement) {
                    ForEach(SoundEnhancement.allCases) { Text($0.label).tag($0) }
                }
                Text(settings.soundEnhancement.explanation).font(.caption).foregroundStyle(.secondary)
            } footer: {
                Text("Sound boost decodes the sound in Video player instead of macOS; Apple Spatial Audio still works for surround tracks. Also in the player's ⋯ menu, or press B.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Output") {
                if let device = monitor.device {
                    LabeledContent("Device", value: "\(device.name) · \(device.transportLabel)")
                    LabeledContent("Video player uses", value: decision(for: device))
                } else {
                    Text("No output device").foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("Add a little room ambience", isOn: $settings.virtualSurroundRoom)
            } header: {
                Text("Virtual Surround")
            } footer: {
                Text("Each surround channel is placed on a virtual speaker (centre 0°, fronts ±30°, surrounds ±110°, rears ±150°) and rendered with Apple’s HRTF; the LFE goes to both ears. Room ambience adds a light reverb that can help the sound feel less “inside your head”. TrueHD Atmos and DTS:X play their channel bed; E-AC-3 is decoded by Video player in this mode.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if !settings.rememberedDevices.isEmpty {
                Section("Remembered headphones") {
                    ForEach(settings.rememberedDevices) { device in
                        HStack {
                            Text(device.name)
                            Spacer()
                            Text(device.virtualSurround ? "Virtual Surround" : "Apple Spatial Audio")
                                .foregroundStyle(.secondary)
                            Button("Forget") { settings.forgetDevice(device.uid) }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func decision(for device: AudioOutputDevice) -> String {
        let remembered = settings.rememberedVirtualSurround(for: device.uid)
        let d = AudioRoutePolicy.decide(mode: settings.audioMode, device: device, remembered: remembered)
        if d.offerVirtualSurround { return "\(d.rendering.label) (Video player will offer Virtual Surround)" }
        return d.rendering.label
    }
}
