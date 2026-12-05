import AppKit
import EkoCore
import SwiftUI

/// The sidebar: search, filters, and every recording grouped by day. Clicking a call opens it on the right;
/// Settings sits at the bottom. Several selected calls can be transcribed, revealed or trashed together.
struct RecordingsSidebar: View {
    @EnvironmentObject private var library: LibraryModel
    @EnvironmentObject private var notes: NotesModel

    var body: some View {
        let rows = library.visible(jobs: notes.jobStates)
        VStack(spacing: 0) {
            filterBar
            if rows.isEmpty {
                empty.frame(maxHeight: .infinity)
            } else {
                list(rows)
            }
            footer(rows)
        }
        .searchable(text: $library.filter.text, placement: .sidebar, prompt: "Search calls and transcripts")
    }

    // MARK: List

    private func list(_ rows: [RecordingItem]) -> some View {
        let byDate = library.sort == .newest || library.sort == .oldest
        return List(selection: $library.selection) {
            ForEach(groups(rows), id: \.title) { group in
                Section {
                    ForEach(group.items) { item in
                        RecordingRow(item: item, job: notes.jobStates[item.id], short: isShort(item), showDate: !byDate,
                                     selected: library.selection.contains(item.id))
                            .tag(item.id)
                            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(group.title.uppercased())
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(Theme.dayHeader)
                        Spacer()
                        Text(group.detail)
                            .font(.system(size: 10.5, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.tertiary)
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 2)
                }
            }
        }
        .listStyle(.sidebar)
        .background(NoRowHighlight())   // the selected row draws its own accent bar
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: RecordingItem.ID.self) { ids in
            menu(ids)
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first { library.open(id) }
        }
        .onDeleteCommand { library.moveToTrash(library.selection) }
        .onChange(of: library.selection) { _, ids in
            if ids.count == 1, let id = ids.first, id != library.openedID || library.section != .recordings { library.open(id) }
        }
    }

    private struct Group { var title: String; var detail: String; var items: [RecordingItem] }

    /// By day when sorted by date; one plain group otherwise.
    private func groups(_ rows: [RecordingItem]) -> [Group] {
        guard library.sort == .newest || library.sort == .oldest else {
            return [Group(title: library.sort.rawValue, detail: "", items: rows)]
        }
        var out: [Group] = []
        let cal = Calendar.current
        for item in rows {
            let title = Self.dayTitle(item.date, cal)
            if out.last?.title == title { out[out.count - 1].items.append(item) } else { out.append(Group(title: title, detail: "", items: [item])) }
        }
        for i in out.indices {
            let n = out[i].items.count
            out[i].detail = "\(n) call\(n == 1 ? "" : "s") · \(Self.hours(out[i].items.compactMap(\.duration).reduce(0, +)))"
        }
        return out
    }

    static func dayTitle(_ date: Date, _ cal: Calendar) -> String {
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: Date())
        return date.formatted(sameYear ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.weekday(.wide).day().month(.wide).year())
    }

    private func isShort(_ item: RecordingItem) -> Bool {
        (item.duration ?? 60) < NotesSettings.load().minimumSeconds
    }

    // MARK: Filters and menus

    private var hasFailed: Bool {
        notes.jobStates.values.contains { if case .failed = $0 { return true }; return false }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Show", selection: $library.filter.status) {
                    Text("All").tag(LibraryFilter.Status.any)
                    Text("To transcribe").tag(LibraryFilter.Status.notTranscribed)
                    Text("Transcribed").tag(LibraryFilter.Status.transcribed)
                    Text("Summarised").tag(LibraryFilter.Status.summarised)
                    if hasFailed || library.filter.status == .failed { Text("Failed").tag(LibraryFilter.Status.failed) }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                Text(statusName).font(.system(size: 12, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Show all calls, or only some")
            if hasFailed, library.filter.status != .failed {
                Button { library.filter.status = .failed } label: {
                    Label("Failed", systemImage: "exclamationmark.triangle.fill").font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.orange)
                .help("Show calls whose transcript failed")
            }
            Spacer()
            if library.filter.period != .all || !library.filter.app.isEmpty || library.filter.hideShort {
                Button("Clear") {
                    let text = library.filter.text
                    library.filter = LibraryFilter()
                    library.filter.text = text
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(Theme.accent)
                .help("Clear the date, app and length filters")
            }
            moreFilters
            sortMenu
        }
        .menuIndicator(.hidden)
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var statusName: String {
        switch library.filter.status {
        case .any: return "All calls"
        case .notTranscribed: return "To transcribe"
        case .transcribed: return "Transcribed"
        case .summarised: return "Summarised"
        case .failed: return "Failed"
        case .notSummarised: return "Not summarised"
        case .inProgress: return "In progress"
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: $library.sort) {
                ForEach(LibraryModel.Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            Image(systemName: "arrow.up.arrow.down").font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Sort")
    }

    private var moreFilters: some View {
        let active = library.filter.period != .all || !library.filter.app.isEmpty || library.filter.hideShort
        return Menu {
            Section("Date") {
                Picker("Date", selection: $library.filter.period) {
                    ForEach(LibraryFilter.Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline).labelsHidden()
            }
            Section("App") {
                Picker("App", selection: $library.filter.app) {
                    Text("Any app").tag("")
                    ForEach(library.apps, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.inline).labelsHidden()
            }
            Divider()
            Toggle("Hide Calls Under \(Int(NotesSettings.load().minimumSeconds)) Seconds", isOn: $library.filter.hideShort)
        } label: {
            Image(systemName: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 13))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Filter by date and app")
    }

    @ViewBuilder
    private func menu(_ ids: Set<RecordingItem.ID>) -> some View {
        let chosen = library.items.filter { ids.contains($0.id) }
        if chosen.count == 1, let item = chosen.first {
            Button("Open") { library.open(item.id) }
            Divider()
            Button(item.hasTranscript ? "Transcribe Again…" : "Transcribe") { notes.transcribe(item.url) }
            Button("Summarise Again…") { notes.summarise(item.url) }.disabled(!item.hasTranscript)
        } else if !chosen.isEmpty {
            Button("Transcribe \(chosen.count) Recordings") { library.transcribe(ids) }
        }
        if !chosen.isEmpty {
            Divider()
            Button("Show in Finder") { library.reveal(ids) }
            Divider()
            Button("Move to Trash…", role: .destructive) { library.moveToTrash(ids) }
        }
    }

    // MARK: Bits

    /// Settings, always at the bottom, and what the list holds.
    private func footer(_ rows: [RecordingItem]) -> some View {
        let on = library.section == .settings
        return HStack(spacing: 8) {
            Button { library.section = .settings } label: {
                HStack(spacing: 7) {
                    Image(systemName: "gearshape").font(.system(size: 13, weight: .medium))
                    Text("Settings").font(.system(size: 13, weight: on ? .semibold : .regular))
                }
                .foregroundStyle(on ? Theme.accent : Theme.ink)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(on ? Theme.accent.opacity(0.13) : Color.clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help("Settings (⌘,)")
            Spacer()
            Text(summary(rows))
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(Theme.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    @ViewBuilder
    private var empty: some View {
        if library.items.isEmpty {
            ContentUnavailableView("No recordings yet", systemImage: "waveform",
                                   description: Text("Calls you record appear here."))
        } else {
            ContentUnavailableView {
                Label("Nothing matches", systemImage: "magnifyingglass")
            } description: {
                Text("Try other words or filters.")
            } actions: {
                Button("Show all recordings") { library.filter = LibraryFilter() }
            }
        }
    }

    private func summary(_ rows: [RecordingItem]) -> String {
        let total = rows.compactMap(\.duration).reduce(0, +)
        let count = rows.count == library.items.count ? "\(rows.count) calls" : "\(rows.count) of \(library.items.count)"
        return "\(count) · \(Self.hours(total))"
    }

    static func hours(_ t: TimeInterval) -> String {
        let m = Int(t) / 60
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }
}

/// Right-hand side when nothing, or several calls, are selected.
struct NoCallOpenView: View {
    @EnvironmentObject private var library: LibraryModel

    var body: some View {
        let n = library.selection.count
        if n > 1 {
            ContentUnavailableView {
                Label("\(n) calls selected", systemImage: "checklist")
            } actions: {
                HStack {
                    Button("Transcribe") { library.transcribe(library.selection) }
                    Button("Show in Finder") { library.reveal(library.selection) }
                    Button("Move to Trash…") { library.moveToTrash(library.selection) }
                }
            }
        } else if library.items.isEmpty {
            ContentUnavailableView("No recordings yet", systemImage: "waveform",
                                   description: Text("Calls you record appear here, with their transcripts and summaries."))
        } else {
            ContentUnavailableView("Select a call", systemImage: "waveform",
                                   description: Text("Its summary, transcript and player open here."))
        }
    }
}

/// One call in the sidebar, like a newspaper schedule: time and length in a narrow column on the left, title and
/// people on the right, a hairline rule below. ▶ shows on hover or for the selected call; T/S only while something
/// is pending or failed (done is the normal state).
struct RecordingRow: View {
    let item: RecordingItem
    let job: JobStatus?
    let short: Bool
    var showDate = false
    var selected = false
    @EnvironmentObject private var library: LibraryModel
    @EnvironmentObject private var player: Player
    @State private var hovering = false

    var body: some View {
        let active = player.loaded == item.url
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .trailing, spacing: 3) {
                if showDate {
                    Text(item.date.formatted(.dateTime.day().month(.abbreviated)))
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(item.date.formatted(.dateTime.hour().minute()))
                    .font(.system(size: showDate ? 11 : 12, weight: showDate ? .regular : .semibold))
                Text(item.duration.map(Timestamp.short) ?? "—")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
            }
            .monospacedDigit()
            .foregroundStyle(Theme.secondary)
            .frame(width: 62, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.heading)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                    .help(item.heading)
                HStack(spacing: 6) {
                    // No people known: the app ("Chrome call") if the title is a summary title, else a dash.
                    Text(!item.participants.isEmpty ? item.participants.joined(separator: ", ")
                         : item.summaryTitle != nil ? item.title : "—")
                        .lineLimit(1).truncationMode(.tail)
                        .help(item.participants.isEmpty ? "No participants known yet" : item.participants.joined(separator: ", "))
                    Spacer(minLength: 4)
                    StatusMark(item: item, job: job)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 11)
            .overlay(alignment: .leading) { Rectangle().fill(Theme.hairline).frame(width: 1) }   // the column rule
            Button { play(active) } label: {
                Image(systemName: active && player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(active ? Color.white : Theme.accent)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(active ? Theme.accent : Theme.accent.opacity(0.13)))
                    .contentTransition(.symbolEffect(.replace))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(active && player.isPlaying ? "Pause" : "Play")
            .opacity(hovering || selected || active ? 1 : 0)
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .background(selected ? Theme.accent.opacity(0.07) : Color.clear)
        .overlay(alignment: .leading) {   // selected: an accent bar at the left edge
            if selected { Rectangle().fill(Theme.accent).frame(width: 3) }
        }
        .opacity(short && !selected ? 0.55 : 1)
        .padding(.bottom, 1)
        .background(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }   // the rule below
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
    }

    /// The list and the open call share one player: ▶ opens the call and plays it there.
    private func play(_ active: Bool) {
        if active { player.toggle(); return }
        library.open(item.id)
        Task { await player.toggle(item) }
    }
}

/// Turns off the list's own selection colour (a full-width bar), so the selected card's outline shows instead.
private struct NoRowHighlight: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Finder() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Finder)?.apply() }

    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { self.apply() }
        }

        func apply() {
            guard let root = window?.contentView else { return }
            for table in Self.tables(in: root) where table.selectionHighlightStyle != .none {
                table.selectionHighlightStyle = .none
            }
        }

        private static func tables(in view: NSView) -> [NSTableView] {
            (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap { tables(in: $0) }
        }
    }
}

/// Transcript status at a glance: done, waiting, running or failed.
private struct StatusMark: View {
    let item: RecordingItem
    let job: JobStatus?

    var body: some View {
        // Two slots, transcript then summary: its icon when the file exists, an hourglass while it is queued or
        // being made, nothing otherwise. A failed job shows one warning instead of the hourglasses.
        HStack(spacing: 6) {
            if job == nil { EmptyView() } else {
            if case let .failed(error) = job {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("Failed: \(error)")
            }
            slot("T", done: item.hasTranscript, what: "Transcript")
            slot("S", done: item.hasSummary, what: "Summary")
            }
        }
    }

    @ViewBuilder private func slot(_ letter: String, done: Bool, what: String) -> some View {
        if done {
            Badge(letter: letter, pending: false).help("\(what) available")
        } else {
            switch job {
            case .running:
                Badge(letter: letter, pending: true).help("\(what) pending: being made now")
            case let .waiting(error):
                Badge(letter: letter, pending: true)
                    .help("\(what) pending: queued" + (error.map { ". Last try: \($0)" } ?? ""))
            case .failed, nil:
                EmptyView()
            }
        }
    }
}

/// "T" or "S" in a small square: accent when the file is there, grey with a dotted border while it is pending.
private struct Badge: View {
    let letter: String
    let pending: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        Text(letter)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(pending ? Theme.tertiary : Theme.accent)
            .frame(width: 14, height: 14)
            .background(shape.fill(pending ? Color.clear : Theme.accent.opacity(0.14)))
            .overlay(shape.strokeBorder(pending ? Theme.tertiary : Theme.accent,
                                        style: StrokeStyle(lineWidth: 1, dash: pending ? [2, 1.5] : [])))
    }
}

/// While a call is being recorded: a pill at the top centre of every Library page, with the running time and Stop
/// (the file itself is listed once it is saved).
struct RecordingNowBar: View {
    @EnvironmentObject private var recorder: RecorderModel

    var body: some View {
        VStack(spacing: 0) { if recorder.isRecording { pill } }
            .animation(.easeOut(duration: 0.25), value: recorder.isRecording)
    }

    private var pill: some View {
            HStack(spacing: 12) {
                Image(systemName: "record.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.red)
                    .symbolEffect(.pulse, options: .repeating)
                Text("Recording").font(.system(size: 13, weight: .semibold))
                Text(recorder.elapsedText)
                    .font(.system(size: 16, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText())
                Button { recorder.stop("Library") } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Capsule().fill(Theme.accent))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Stop and save the recording")
                .disabled(recorder.isBusy)
            }
            .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
            .background(Capsule().fill(Theme.accent.opacity(0.14)))
            .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.45)))
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}
