import SwiftUI

enum SidebarItem: Hashable {
    case continueWatching, recent, all, movies, tvShows
    case folder(UUID)
}

/// Episodes of one series in the library, grouped by season.
struct SeriesGroup: Identifiable, Hashable {
    var id: String { key }
    let key: String           // lower-cased series name
    let name: String
    let episodes: [MediaItem]

    var seasons: [(season: Int, episodes: [MediaItem])] {
        Dictionary(grouping: episodes) { SubtitleDownloadModel.season($0.movieTitle) ?? 0 }
            .sorted { $0.key < $1.key }
            .map { ($0.key, $0.value.sorted { ($0.movieTitle.episode ?? "") < ($1.movieTitle.episode ?? "") }) }
    }

    static func groups(_ items: [MediaItem]) -> [SeriesGroup] {
        Dictionary(grouping: items.filter(\.isEpisode)) { $0.movieTitle.name.lowercased() }
            .map { SeriesGroup(key: $0.key, name: $0.value[0].movieTitle.name, episodes: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func == (a: SeriesGroup, b: SeriesGroup) -> Bool { a.key == b.key && a.episodes == b.episodes }
    func hash(into h: inout Hasher) { h.combine(key) }
}

/// The main window: library sidebar + list/grid of videos. Drop files anywhere to play them.
struct LibraryView: View {
    let model: AppModel
    @Bindable private var library = LibraryStore.shared
    @State private var selection: SidebarItem? = .continueWatching
    @State private var search = ""
    @State private var openSeries: String?
    @AppStorage("library.grid") private var gridLayout = false

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        } detail: {
            detail
                .searchable(text: $search, placement: .toolbar, prompt: "Search")
        }
        .toolbar {
            ToolbarItem {
                Picker("View", selection: $gridLayout) {
                    Image(systemName: "list.bullet").tag(false)
                    Image(systemName: "square.grid.2x2").tag(true)
                }
                .pickerStyle(.segmented)
                .help("List or grid")
            }
            ToolbarItem {
                Button { library.rescan() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Rescan folders")
                    .disabled(library.folders.isEmpty)
            }
        }
        .onChange(of: selection) { openSeries = nil }
        .dropDestination(for: URL.self) { urls, _ in
            let videos = urls.filter(SupportedMedia.isVideo)
            let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            folders.forEach(library.addFolder)
            if !videos.isEmpty { model.open(videos) }
            return !videos.isEmpty || !folders.isEmpty
        }
        .background(HideOnVideoLaunch())
        .sheet(isPresented: Binding(get: { model.inspector != nil }, set: { if !$0 { model.inspector = nil } })) {
            StreamInspectorSheet(model: model)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Watch") {
                Label("Continue Watching", systemImage: "play.circle").tag(SidebarItem.continueWatching)
                Label("Recently Played", systemImage: "clock").tag(SidebarItem.recent)
            }
            Section("Library") {
                Label("All Videos", systemImage: "film.stack").tag(SidebarItem.all)
                Label("Movies", systemImage: "film").tag(SidebarItem.movies)
                Label("TV Shows", systemImage: "tv").tag(SidebarItem.tvShows)
                ForEach(library.folders) { folder in
                    let offline = library.offlineFolders.contains(folder.id)
                    Label(folder.name, systemImage: offline ? "externaldrive.badge.xmark" : "folder")
                        .foregroundStyle(offline ? .secondary : .primary)
                        .help(offline ? "\(folder.path) — drive not connected" : folder.path)
                        .tag(SidebarItem.folder(folder.id))
                        .contextMenu {
                            Button("Show in Finder") {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
                            }
                            Button("Remove from Library", role: .destructive) { library.removeFolder(folder.id) }
                        }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                if library.scanning {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(library.scanProgress.total > 0
                             ? "Scanning \(library.scanProgress.done)/\(library.scanProgress.total)…" : "Scanning…")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button { library.presentAddFolderPanel() } label: {
                        Label("Add Folder…", systemImage: "plus")
                    }
                    Spacer()
                    OpenSettingsButton { Image(systemName: "gearshape").font(.body) }
                        .help("Settings (⌘,)")
                }
                .buttonStyle(.borderless)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Detail

    @ViewBuilder private var detail: some View {
        switch selection ?? .continueWatching {
        case .continueWatching:
            HistoryList(model: model, entries: filtered(model.history.continueWatching()), showProgress: true,
                        emptyTitle: "Nothing in progress", emptyMessage: "Videos you stop part-way through appear here.",
                        grid: gridLayout)
                .navigationTitle("Continue Watching")
                .id(model.historyVersion)
        case .recent:
            HistoryList(model: model, entries: filtered(model.history.recentlyPlayed()), showProgress: false,
                        emptyTitle: "Nothing played yet", emptyMessage: "Open a video, or drop one here.",
                        grid: gridLayout)
                .navigationTitle("Recently Played")
                .id(model.historyVersion)
        case .all:
            itemsView(filtered(library.items), title: "All Videos")
        case .movies:
            itemsView(filtered(library.items.filter { !$0.isEpisode }), title: "Movies")
        case .tvShows:
            tvShows
        case .folder(let id):
            itemsView(filtered(library.items(in: id)),
                      title: library.folders.first { $0.id == id }?.name ?? "Folder")
        }
    }

    @ViewBuilder private var tvShows: some View {
        let groups = SeriesGroup.groups(filtered(library.items))
        if let key = openSeries, let group = groups.first(where: { $0.key == key }) {
            SeriesView(model: model, group: group) { openSeries = nil }
                .navigationTitle(group.name)
        } else if groups.isEmpty {
            ContentUnavailableView("No TV shows", systemImage: "tv",
                                   description: Text("Episodes named like “Show.Name.S01E02…” are gathered here by series."))
                .navigationTitle("TV Shows")
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 20)], spacing: 22) {
                    ForEach(groups) { group in
                        PosterCard(title: MovieTitle(name: group.name, episode: "S00E00"),
                                   caption: "\(group.seasons.count) season\(group.seasons.count == 1 ? "" : "s") · \(group.episodes.count) episode\(group.episodes.count == 1 ? "" : "s")",
                                   heading: group.name, progress: nil)
                            .onTapGesture { openSeries = group.key }
                    }
                }
                .padding(20)
            }
            .navigationTitle("TV Shows")
        }
    }

    @ViewBuilder private func itemsView(_ items: [MediaItem], title: String) -> some View {
        if library.folders.isEmpty {
            ContentUnavailableView {
                Label("Add your video folders", systemImage: "externaldrive")
            } description: {
                Text("Video player remembers the folders you add (for example on your external SSD) and lists the videos in them.")
            } actions: {
                Button("Add Folder…") { library.presentAddFolderPanel() }.buttonStyle(.borderedProminent)
            }
            .navigationTitle(title)
        } else if items.isEmpty {
            ContentUnavailableView(library.scanning ? "Scanning…" : (search.isEmpty ? "No videos" : "No matches"),
                                   systemImage: "film")
                .navigationTitle(title)
        } else if gridLayout {
            VideoGrid(model: model, items: items).navigationTitle(title)
        } else {
            VideoTable(model: model, items: items).navigationTitle(title)
        }
    }

    private func filtered(_ items: [MediaItem]) -> [MediaItem] {
        let sorted = items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        guard !search.isEmpty else { return sorted }
        return sorted.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.fileName.localizedCaseInsensitiveContains(search)
        }
    }

    private func filtered(_ entries: [HistoryEntry]) -> [HistoryEntry] {
        guard !search.isEmpty else { return entries }
        return entries.filter { $0.displayTitle.localizedCaseInsensitiveContains(search) }
    }
}

// MARK: - List / grid

private struct VideoTable: View {
    let model: AppModel
    let items: [MediaItem]
    @State private var selection = Set<MediaItem.ID>()

    var body: some View {
        Table(items, selection: $selection) {
            TableColumn("Name") { item in
                HStack(spacing: 6) {
                    Image(systemName: "film").foregroundStyle(.secondary)
                    Text(item.title).lineLimit(1)
                    if let entry = model.history.entry(for: item.identity), !entry.finished, entry.position > 30 {
                        ProgressView(value: entry.progress).frame(width: 40).controlSize(.mini)
                    }
                }
                .opacity(LibraryStore.shared.isAvailable(item) ? 1 : 0.4)
            }
            .width(min: 220, ideal: 380)
            TableColumn("IMDb") { item in
                if let rating = MovieInfoStore.shared.facts(for: item.movieTitle)?.rating {
                    Label(rating, systemImage: "star.fill").labelStyle(RatingLabelStyle())
                }
            }
            .width(60)
            TableColumn("Duration") { item in Text(Formatting.time(item.duration)).monospacedDigit() }
                .width(70)
            TableColumn("Resolution") { item in Text(item.resolutionLabel ?? "—") }
                .width(70)
            TableColumn("Format") { item in BadgeRow(item: item) }
                .width(min: 120, ideal: 160)
            TableColumn("Audio") { item in Text(item.audioSummary ?? "—").foregroundStyle(.secondary).lineLimit(1) }
                .width(min: 100, ideal: 150)
            TableColumn("Size") { item in Text(Formatting.fileSize(item.fileSize) ?? "") .foregroundStyle(.secondary) }
                .width(70)
        }
        .contextMenu(forSelectionType: MediaItem.ID.self) { ids in
            ItemMenu(model: model, items: items.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            if let item = items.first(where: { ids.contains($0.id) }) { model.play(item.url) }
        }
    }
}

private struct VideoGrid: View {
    let model: AppModel
    let items: [MediaItem]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 20)], spacing: 22) {
                ForEach(items) { item in
                    let entry = model.history.entry(for: item.identity)
                    PosterCard(title: item.movieTitle,
                               caption: [item.movieTitle.subtitle, Formatting.time(item.duration)].compactMap { $0 }.joined(separator: " · "),
                               heading: item.isEpisode ? item.movieTitle.name : item.movieTitle.title,
                               progress: entry.flatMap { !$0.finished && $0.position > 30 ? $0.progress : nil })
                        .opacity(LibraryStore.shared.isAvailable(item) ? 1 : 0.4)
                        .onTapGesture(count: 2) { model.play(item.url) }
                        .contextMenu { ItemMenu(model: model, items: [item]) }
                        .help(item.fileName)
                }
            }
            .padding(20)
        }
    }
}

/// A poster with the title, rating and a caption under it; a coloured placeholder until the
/// poster arrives (or when there's no OMDb key).
struct PosterCard: View {
    let title: MovieTitle
    let caption: String
    let heading: String
    let progress: Double?
    private let store = MovieInfoStore.shared

    var body: some View {
        let facts = store.facts(for: title)
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottom) {
                Group {
                    if let image = store.poster(for: title) {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Placeholder(name: heading)
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity)
                .aspectRatio(2 / 3, contentMode: .fit)
                .clipped()
                if let progress {
                    GeometryReader { g in
                        Capsule().fill(.black.opacity(0.5)).frame(height: 4)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color.accentColor).frame(width: g.size.width * progress, height: 4)
                            }
                    }
                    .frame(height: 4)
                    .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if let rating = facts?.rating {
                    Label(rating, systemImage: "star.fill").labelStyle(RatingLabelStyle())
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.black.opacity(0.7), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(6)
                }
            }
            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            if !heading.isEmpty { Text(heading).font(.callout.weight(.medium)).lineLimit(2) }
            if !caption.isEmpty {
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .task(id: title.name + "\(title.year ?? 0)") { await store.load(title) }
    }

    private struct Placeholder: View {
        let name: String
        var body: some View {
            let hue = Double(abs(name.hashValue % 360)) / 360
            LinearGradient(colors: [Color(hue: hue, saturation: 0.45, brightness: 0.45),
                                    Color(hue: hue, saturation: 0.55, brightness: 0.22)],
                           startPoint: .top, endPoint: .bottom)
                .overlay {
                    Text(name).font(.headline).multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.9)).padding(10)
                }
        }
    }
}

/// "★ 7.4" in IMDb yellow.
struct RatingLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.foregroundStyle(Color(red: 0.96, green: 0.77, blue: 0.09)).font(.caption2)
            configuration.title.font(.caption.weight(.semibold)).monospacedDigit()
        }
    }
}

/// One series: poster and plot, then its episodes season by season.
private struct SeriesView: View {
    let model: AppModel
    let group: SeriesGroup
    let back: () -> Void
    private let store = MovieInfoStore.shared

    var body: some View {
        let title = MovieTitle(name: group.name, episode: "S00E00")
        let facts = store.facts(for: title)
        List {
            HStack(alignment: .top, spacing: 18) {
                PosterCard(title: title, caption: "", heading: "", progress: nil).frame(width: 130)
                VStack(alignment: .leading, spacing: 6) {
                    Button { back() } label: { Label("TV Shows", systemImage: "chevron.left") }
                        .buttonStyle(.link)
                    Text(facts?.title ?? group.name).font(.largeTitle.bold())
                    HStack(spacing: 8) {
                        if let rating = facts?.rating { Label(rating, systemImage: "star.fill").labelStyle(RatingLabelStyle()) }
                        if let year = facts?.year { Text(year).foregroundStyle(.secondary) }
                        if let genre = facts?.genre { Text(genre).foregroundStyle(.secondary) }
                    }
                    if let plot = facts?.plot { Text(plot).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            .padding(.vertical, 8)
            ForEach(group.seasons, id: \.season) { season in
                Section(season.season == 0 ? "Episodes" : "Season \(season.season)") {
                    ForEach(season.episodes) { item in
                        let entry = model.history.entry(for: item.identity)
                        HStack(spacing: 10) {
                            Image(systemName: entry?.finished == true ? "checkmark.circle.fill" : "play.circle")
                                .foregroundStyle(entry?.finished == true ? .green : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.movieTitle.subtitle ?? item.title).lineLimit(1)
                                if let entry, !entry.finished, entry.position > 30 {
                                    ProgressView(value: entry.progress).frame(width: 120).controlSize(.mini)
                                }
                            }
                            Spacer()
                            BadgeRow(item: item)
                            Text(Formatting.time(item.duration)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .opacity(LibraryStore.shared.isAvailable(item) ? 1 : 0.4)
                        .onTapGesture(count: 2) { model.play(item.url) }
                        .contextMenu { ItemMenu(model: model, items: [item]) }
                    }
                }
            }
        }
    }
}

/// "4K  DV  Atmos" badges.
struct BadgeRow: View {
    let item: MediaItem

    var body: some View {
        HStack(spacing: 4) {
            ForEach(item.badges, id: \.self) { BadgeView(text: $0) }
            if !item.readable { BadgeView(text: "Unreadable") }
        }
    }
}

private struct ItemMenu: View {
    let model: AppModel
    let items: [MediaItem]

    var body: some View {
        if let item = items.first {
            Button("Play") { model.play(item.url) }
            if model.history.resumePosition(for: item.identity) != nil {
                Button("Play from Beginning") { model.play(item.url, startOver: true) }
            }
            Divider()
            Button("Get Info") { model.inspect(item.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url)) }
            if model.history.entry(for: item.identity) != nil {
                Button("Forget Playback Position") { model.forget(item.identity) }
            }
        }
    }
}

// MARK: - History lists

private struct HistoryList: View {
    let model: AppModel
    let entries: [HistoryEntry]
    let showProgress: Bool
    let emptyTitle: String
    let emptyMessage: String
    var grid = false

    var body: some View {
        if entries.isEmpty {
            ContentUnavailableView(emptyTitle, systemImage: showProgress ? "play.circle" : "clock",
                                   description: Text(emptyMessage))
        } else if grid {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 20)], spacing: 22) {
                    ForEach(entries, id: \.identity) { entry in
                        let t = entry.movieTitle
                        PosterCard(title: t,
                                   caption: showProgress ? "\(Formatting.time(entry.remaining)) left"
                                                         : (t.subtitle ?? Formatting.time(entry.duration)),
                                   heading: t.episode != nil ? t.name : t.title,
                                   progress: showProgress || (!entry.finished && entry.position > 30) ? entry.progress : nil)
                            .onTapGesture(count: 2) { model.play(entry.url) }
                            .contextMenu { menu(entry) }
                            .help(entry.url.lastPathComponent)
                    }
                }
                .padding(20)
            }
        } else {
            List(entries, id: \.identity) { entry in
                HistoryRow(entry: entry, item: LibraryStore.shared.item(for: entry.identity), showProgress: showProgress)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { model.play(entry.url) }
                    .contextMenu { menu(entry) }
            }
        }
    }

    @ViewBuilder private func menu(_ entry: HistoryEntry) -> some View {
        Button("Play") { model.play(entry.url) }
        Button("Play from Beginning") { model.play(entry.url, startOver: true) }
        Button("Get Info") { model.inspect(entry.url) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
        Divider()
        Button("Remove from History") { model.forget(entry.identity) }
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    let item: MediaItem?
    let showProgress: Bool

    var body: some View {
        HStack(spacing: 12) {
            SmallPoster(title: entry.movieTitle, finished: entry.finished)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.displayTitle).font(.body.weight(.medium)).lineLimit(1)
                HStack(spacing: 8) {
                    if showProgress {
                        ProgressView(value: entry.progress).frame(width: 120).controlSize(.small)
                        Text("\(Formatting.time(entry.remaining)) left").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(entry.lastPlayed, style: .relative).font(.caption).foregroundStyle(.secondary)
                        Text("ago").font(.caption).foregroundStyle(.secondary)
                    }
                    if let item { BadgeRow(item: item) }
                }
            }
            Spacer()
            Text(Formatting.time(entry.duration)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// Hides the library window before it's shown when the app was started by opening a video
/// (double-click in Finder, Open With, a drop on the Dock icon). It stays available from the
/// Window menu and the Dock icon.
private struct HideOnVideoLaunch: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, LibraryLaunch.hideOnLaunch else { return }
            LibraryLaunch.hideOnLaunch = false
            window.orderOut(nil)
            // SwiftUI may still bring it forward as launch finishes.
            DispatchQueue.main.async { window.orderOut(nil) }
        }
    }
}

/// A small poster for history rows (falls back to a play symbol).
private struct SmallPoster: View {
    let title: MovieTitle
    let finished: Bool
    private let store = MovieInfoStore.shared

    var body: some View {
        Group {
            if let image = store.poster(for: title) {
                Image(nsImage: image).resizable().aspectRatio(2 / 3, contentMode: .fill)
                    .frame(width: 34, height: 51)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(alignment: .bottomTrailing) {
                        if finished { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).background(Circle().fill(.white)).font(.caption) }
                    }
            } else {
                Image(systemName: finished ? "checkmark.circle.fill" : "play.circle")
                    .font(.title2).foregroundStyle(finished ? .green : .secondary)
                    .frame(width: 34)
            }
        }
        .task(id: title.name) { await store.load(title) }
    }
}
