import SwiftUI

/// "Trascrizione": speaker turns with clickable times and a search that highlights and counts the matches.
struct TranscriptView: View {
    @Bindable var model: NotesWindowModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.notesSnapshot) private var snapshot

    var body: some View {
        let theme = NotesTheme(scheme)
        let rows = model.transcriptRows
        let query = model.search.trimmingCharacters(in: .whitespaces)
        let matches = rows.map { Self.matchCount(in: $0.text, query: query) }
        let total = matches.reduce(0, +)
        VStack(alignment: .leading, spacing: 12) {
            searchField(theme, query: query, total: total)
            if snapshot {
                list(rows, query: query, theme: theme)
            } else {
                ScrollViewReader { proxy in
                    ScrollView { list(rows, query: query, theme: theme) }
                        .onChange(of: query) { _, _ in
                            if let first = matches.firstIndex(where: { $0 > 0 }) {
                                withAnimation { proxy.scrollTo(rows[first].id, anchor: .top) }
                            }
                        }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: snapshot ? nil : .infinity, alignment: .topLeading)
    }

    private func searchField(_ theme: NotesTheme, query: String, total: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(theme.secondary)
            if snapshot {
                Text(model.search.isEmpty ? L10n.text("search_transcript") : model.search)
                    .foregroundStyle(model.search.isEmpty ? theme.secondary : theme.fg)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(L10n.text("search_transcript"), text: $model.search).textFieldStyle(.plain)
            }
            if !query.isEmpty {
                Text(total == 0 ? L10n.text("no_results") : L10n.format("search_results", total))
                    .font(.system(size: 11)).foregroundStyle(theme.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.buttonBackground))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.buttonEdge, lineWidth: 0.5))
    }

    private func list(_ rows: [TranscriptRow], query: String, theme: NotesTheme) -> some View {
        let styles = model.speakerStyles
        let playable = model.videoURL != nil
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    TimeChip(seconds: row.startS, duration: model.duration, enabled: playable, action: model.play(at:))
                        .frame(width: 64, alignment: .leading)
                    HStack(spacing: 6) {
                        Dot(color: row.speaker.flatMap { styles[$0]?.color } ?? theme.secondary, size: 7)
                        Text(row.speaker.map { styles[$0]?.name ?? $0 } ?? "—").lineLimit(1)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 110, alignment: .leading)
                    Text(Self.highlighted(row.text, query: query))
                        .font(.system(size: 13)).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { Rectangle().fill(theme.separator).frame(height: 0.5) }
                .id(row.id)
            }
        }
    }

    static let searchOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    static func matchCount(in text: String, query: String) -> Int {
        guard !query.isEmpty else { return 0 }
        var count = 0
        var range = text.startIndex..<text.endIndex
        while let found = text.range(of: query, options: searchOptions, range: range) {
            count += 1
            range = found.upperBound..<text.endIndex
        }
        return count
    }

    static func highlighted(_ text: String, query: String) -> AttributedString {
        var attributed = AttributedString(text)
        guard !query.isEmpty else { return attributed }
        var searchStart = attributed.startIndex
        while searchStart < attributed.endIndex,
            let found = attributed[searchStart...].range(of: query, options: searchOptions)
        {
            attributed[found].backgroundColor = NotesTheme.match
            searchStart = found.upperBound
        }
        return attributed
    }
}
