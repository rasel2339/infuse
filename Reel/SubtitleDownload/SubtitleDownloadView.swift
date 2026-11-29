import SwiftUI

/// Search and download state for the "Download Subtitles" sheet.
@MainActor
@Observable
final class SubtitleDownloadModel {
    enum Phase: Equatable {
        case idle, searching, downloading(Int), done(String), failed(String)
    }

    let video: URL
    let movieTitle: MovieTitle
    var query: String
    var language: String
    var results: [SubtitleSearchResult] = []
    var phase: Phase = .idle
    var searched = false
    @ObservationIgnored private var hash: String?
    @ObservationIgnored private let addToPlayer: (URL) async throws -> Void

    init(video: URL, movieTitle: MovieTitle, addToPlayer: @escaping (URL) async throws -> Void) {
        self.video = video
        self.movieTitle = movieTitle
        self.addToPlayer = addToPlayer
        query = movieTitle.name
        language = SubtitleDownloads.language
    }

    var hasAPIKey: Bool { !SubtitleDownloads.apiKey.isEmpty }

    var isBusy: Bool {
        switch phase { case .searching, .downloading: return true; default: return false }
    }

    func search() async {
        guard !isBusy else { return }
        SubtitleDownloads.language = language
        phase = .searching
        do {
            let client = try await SubtitleDownloads.client()
            if hash == nil {
                let video = self.video
                hash = try? await Task.detached(priority: .userInitiated) { try MovieHash.compute(video) }.value
            }
            let languages = [language]
            let text = query.trimmingCharacters(in: .whitespaces)
            let fileHash = hash
            // The hash finds subtitles made for this exact file; the title search finds the rest.
            async let byHash: [SubtitleSearchResult] = {
                guard let fileHash else { return [] }
                return (try? await client.search(.init(movieHash: fileHash, languages: languages))) ?? []
            }()
            async let byTitle: [SubtitleSearchResult] = text.isEmpty ? [] : client.search(.init(
                text: text, languages: languages,
                year: text == movieTitle.name && movieTitle.episode == nil ? movieTitle.year : nil,
                season: text == movieTitle.name ? Self.season(movieTitle) : nil,
                episode: text == movieTitle.name ? Self.episode(movieTitle) : nil))
            let hashed = await byHash
            let titled = try await byTitle
            results = OpenSubtitlesClient.merge(hashed, titled)
            searched = true
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func download(_ result: SubtitleSearchResult) async {
        guard !isBusy else { return }
        phase = .downloading(result.fileID)
        do {
            let client = try await SubtitleDownloads.client()
            let file = try await client.download(fileID: result.fileID)
            let saved = try SubtitleDownloads.save(file.data, for: video, language: result.language,
                                                   fileName: file.fileName ?? result.fileName)
            try await addToPlayer(saved)
            var message = "Saved as \(saved.lastPathComponent) and turned on."
            if let remaining = file.remaining { message += " \(remaining) downloads left today." }
            phase = .done(message)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    nonisolated static func season(_ t: MovieTitle) -> Int? { t.episode.flatMap { Int($0.dropFirst().prefix(2)) } }
    nonisolated static func episode(_ t: MovieTitle) -> Int? { t.episode.flatMap { Int($0.suffix(from: $0.index($0.startIndex, offsetBy: 4))) } }
}

/// VLC-style subtitle download: search OpenSubtitles.com, pick one, it's saved next to the video
/// and switched on.
struct SubtitleDownloadView: View {
    @State var model: SubtitleDownloadModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Download Subtitles").font(.title2.bold())
                Spacer()
                Text("OpenSubtitles.com").font(.caption).foregroundStyle(.secondary)
            }

            if !model.hasAPIKey {
                missingKey
            } else {
                searchBar
                resultsList
                status
            }

            HStack {
                OpenSettingsButton(.downloads) { Text("Account Settings…") }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 640, height: 480)
        .task { if model.hasAPIKey && !model.searched { await model.search() } }
    }

    private var missingKey: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("An OpenSubtitles API key is needed", systemImage: "key")
                .font(.headline)
            Text("OpenSubtitles asks every app to use a free API key. Create an account at opensubtitles.com, add an API consumer under your profile, and paste its key in Settings › Subtitle Downloads. Logging in there too raises your daily download limit.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Link("Open opensubtitles.com", destination: URL(string: "https://www.opensubtitles.com/en/consumers")!)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var searchBar: some View {
        HStack {
            TextField("Movie or show name", text: $model.query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await model.search() } }
            Picker("Language", selection: $model.language) {
                ForEach(SubtitleDownloads.languages, id: \.code) { Text($0.name).tag($0.code) }
            }
            .labelsHidden()
            .frame(width: 170)
            Button("Search") { Task { await model.search() } }
                .disabled(model.isBusy)
                .keyboardShortcut(.defaultAction)
        }
    }

    private var resultsList: some View {
        List(model.results) { result in
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(result.release).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 6) {
                        Text(SubtitleDownloads.languageName(result.language))
                        Text("·")
                        Text("\(result.downloads.formatted()) downloads")
                        if result.matchesFile { Badge("Matches this file", color: .green) }
                        if result.hearingImpaired { Badge("SDH", color: .secondary) }
                        if result.machineTranslated { Badge("Machine translated", color: .orange) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if model.phase == .downloading(result.fileID) {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Download") { Task { await model.download(result) } }
                        .disabled(model.isBusy)
                }
            }
            .padding(.vertical, 2)
        }
        .overlay {
            if model.phase == .searching {
                ProgressView("Searching…")
            } else if model.searched && model.results.isEmpty {
                ContentUnavailableView("No subtitles found", systemImage: "captions.bubble",
                                       description: Text("Try a shorter name or another language."))
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch model.phase {
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        case .done(let message):
            Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        default:
            EmptyView()
        }
    }
}

private struct Badge: View {
    let text: String
    let color: Color
    init(_ text: String, color: Color) { self.text = text; self.color = color }
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .foregroundStyle(color)
            .overlay(Capsule().strokeBorder(color.opacity(0.6)))
    }
}
