import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The playing song's lyrics: read along, find them, edit lines, time them by tapping, and publish
/// the user's own version to LRCLIB.
struct LyricsWindowView: View {
    let model: AppModel

    private enum Mode { case view, find, edit, time }

    @LocalState private var mode = Mode.view
    /// The song being worked on, in case the player moves on mid-way.
    @LocalState private var song: Track?
    @LocalState private var draft = ""
    /// The draft is words found on the web, which may be shown but not published.
    @LocalState private var isFromWeb = false
    @FocusState private var writing: Bool
    @LocalState private var session: TimingSession?
    @LocalState private var monitor: Any?
    @LocalState private var searchTitle = ""
    @LocalState private var searchArtist = ""
    @LocalState private var matches: [LyricsMatch] = []
    @LocalState private var searching: Task<Void, Never>?
    @LocalState private var notice: String?
    @LocalState private var problem: String?
    @LocalState private var confirmingPublish = false
    @LocalState private var confirmingStartOver = false
    @LocalState private var publishing: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let track = mode == .view ? model.track : song { header(track) }
            switch mode {
            case .view: viewing
            case .find: finding
            case .edit: editing
            case .time: if let session { timing(session) }
            }
            if let message = problem ?? notice {
                Label(message, systemImage: problem == nil ? "info.circle" : "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(problem == nil ? .secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24).padding(.bottom, 16)
            }
        }
        .frame(minWidth: 480, maxWidth: .infinity, minHeight: 460, maxHeight: .infinity, alignment: .topLeading)
        .background { backdrop }
        .toolbar { toolbar }
        // Closing the window ends timing; the key monitor must not outlive it.
        .onDisappear { leave() }
        .confirmationDialog("Publish these lyrics to LRCLIB?", isPresented: $confirmingPublish) {
            Button("Publish") { publish() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("LRCLIB is a public database: anyone can see and download what you publish, and you can't remove it yourself. Lyrics usually belong to their songwriters, so only publish lyrics you're comfortable sharing.")
        }
        .confirmationDialog("Look these lyrics up again?", isPresented: $confirmingStartOver) {
            Button(model.isMine ? "Delete My Version" : "Look Up Again", role: model.isMine ? .destructive : nil) { startOver() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.isMine ? "Your timing and edits for this song will be deleted from this Mac." : "The lyrics shown now will be replaced by the best match.")
        }
    }

    // MARK: Frame

    /// The artwork's colors, blurred far enough that text stays readable on any cover.
    private var backdrop: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if let artwork = model.artwork {
                Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                    .blur(radius: 70, opaque: true).saturation(1.3)
                    .overlay(.black.opacity(0.5))
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.4), value: model.artwork)
        .accessibilityHidden(true)
    }

    private func header(_ track: Track) -> some View {
        // Working on a song goes on after the player has moved to the next one.
        let artwork = model.track?.title == track.title ? model.artwork : nil
        return HStack(spacing: 14) {
            ZStack {
                Rectangle().fill(.white.opacity(0.1))
                if let artwork {
                    Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "music.note").font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 60, height: 60)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.title3.weight(.semibold)).lineLimit(1)
                if !track.artist.isEmpty { Text(track.artist).foregroundStyle(.secondary).lineLimit(1) }
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 14)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        switch mode {
        case .find: return "Pick the lyrics that fit"
        case .edit: return "Editing"
        case .time: return "Timing"
        case .view: break
        }
        let lyrics = model.effectiveLyrics
        if lyrics.isEmpty {
            guard model.status == .loading else { return "No lyrics yet" }
            return model.isOffline ? "Can't reach LRCLIB, trying again…" : "Looking for lyrics…"
        }
        let from = switch (model.isMine, model.lyricsSource) {
        case (true, let source?): "Your version of \(source)'s lyrics"
        case (true, nil): "Your version"
        case (false, let source?): "From \(source), only shown on this Mac"
        case (false, nil): "From LRCLIB"
        }
        return from + (lyrics.synced.isEmpty ? " · not synced" : "")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarSpacer(.flexible)
        ToolbarItemGroup(placement: .primaryAction) {
            switch mode {
            case .view:
                Button("Find Lyrics", systemImage: "magnifyingglass", action: startFinding)
                    .help("Find other lyrics for this song").disabled(model.track == nil)
                Button("Edit", systemImage: "square.and.pencil", action: startEditing)
                    .help("Edit, paste or write lyrics").disabled(model.track == nil)
                Button("Time by Tapping", systemImage: "metronome", action: startTiming)
                    .help("Time the lyrics by tapping along").disabled(model.effectiveLyrics.isEmpty)
                Menu("More", systemImage: "ellipsis") {
                    Button("Publish to LRCLIB…", systemImage: "square.and.arrow.up") { confirmingPublish = true }
                        .disabled(!model.canPublish || publishing != nil)
                    if let source = model.lyricsSource {
                        Text("Lyrics from \(source) can't be published")
                    } else if !model.isMine {
                        Text("Only your own version can be published")
                    }
                    Divider()
                    Button(model.isMine ? "Delete My Version…" : "Look Up Again…", systemImage: "arrow.counterclockwise") { confirmingStartOver = true }
                        .disabled(model.track == nil)
                }
            case .find:
                Button("Done", action: leave)
            case .edit:
                Button("Cancel", action: leave)
                Button("Save", action: saveEdit)
                    .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            case .time:
                Button("Cancel", action: leave)
                Button("Save", action: saveTiming)
                    .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                    .disabled(session?.isComplete != true)
            }
        }
    }

    /// Back to the lyrics from finding, editing or timing, dropping whatever was unfinished.
    private func leave() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        session = nil
        searching?.cancel()
        searching = nil
        matches = []
        problem = nil
        mode = .view
    }

    /// Starts working on the playing song.
    private func enter(_ new: Mode) -> Track? {
        guard let track = model.track else { return nil }
        song = track
        problem = nil
        notice = nil
        mode = new
        return track
    }

    // MARK: Reading along

    @ViewBuilder
    private var viewing: some View {
        let lyrics = model.effectiveLyrics
        if model.track == nil {
            ContentUnavailableView("Nothing Playing", systemImage: "music.note",
                                   description: Text("Play a song in Spotify or Telegram to see its lyrics."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if lyrics.isEmpty, model.status == .loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if lyrics.isEmpty {
            ContentUnavailableView {
                Label("No Lyrics Yet", systemImage: "quote.bubble")
            } description: {
                Text("LRCLIB doesn't have this song. Other sites might.")
            } actions: {
                Button("Find Lyrics", action: startFinding).buttonStyle(.borderedProminent).controlSize(.large)
                Button("Write or Paste…", action: startEditing).controlSize(.large)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            reading(lyrics)
            if !lyrics.synced.isEmpty { timingBar }
        }
    }

    private func reading(_ lyrics: Lyrics) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    if lyrics.synced.isEmpty {
                        ForEach(lyrics.plain.indices, id: \.self) { i in line(lyrics.plain[i], stamp: nil, emphasis: 0.85) }
                    } else {
                        ForEach(lyrics.synced.indices, id: \.self) { i in
                            line(lyrics.synced[i].text, stamp: Self.clock(lyrics.synced[i].time), emphasis: i == model.lineIndex ? 1 : 0.4)
                        }
                    }
                }
                .textSelection(.enabled)
                .padding(.horizontal, 24).padding(.vertical, 24)
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04),
                                         .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .onChange(of: model.lineIndex, initial: true) { _, current in
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(max(current, 0), anchor: .center) }
            }
        }
    }

    /// `stamp` is the line's time, empty for one that has none yet, or nil to leave the column out.
    private func line(_ text: String, stamp: String?, emphasis: Double) -> some View {
        let rightToLeft = isRightToLeft(text)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let stamp, !rightToLeft { self.stamp(stamp) }
            Text(text.isEmpty ? "♪" : text)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(rightToLeft ? .trailing : .leading)
                .frame(maxWidth: .infinity, alignment: rightToLeft ? .trailing : .leading)
            if let stamp, rightToLeft { self.stamp(stamp) }
        }
        .opacity(emphasis)
        .animation(.easeInOut(duration: 0.25), value: emphasis)
        .accessibilityElement(children: .combine)
    }

    private func stamp(_ time: String) -> some View {
        Text(time).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let tenths = Int((max(seconds, 0) * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }

    private var timingBar: some View {
        HStack(spacing: 10) {
            Text("Timing").foregroundStyle(.secondary)
            nudge("Show lyrics earlier", "minus", by: -TimingNudge.step)
            Text(model.timingOffset == 0 ? "On time" : String(format: "%+.2fs", model.timingOffset))
                .monospacedDigit().frame(width: 64)
            nudge("Show lyrics later", "plus", by: TimingNudge.step)
            Spacer()
            if publishing != nil {
                ProgressView().controlSize(.small)
                Button("Stop Publishing", action: cancelPublishing)
            }
        }
        .buttonStyle(.glass)
        .font(.callout)
        .padding(.horizontal, 24).padding(.vertical, 14)
    }

    private func nudge(_ title: String, _ symbol: String, by change: TimeInterval) -> some View {
        Button { model.adjustTiming(by: change) } label: { Image(systemName: symbol).frame(width: 14, height: 18) }
            .buttonBorderShape(.circle)
            .help(title)
            .accessibilityLabel(title)
    }

    // MARK: Finding

    private var finding: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                field("Title", $searchTitle)
                field("Artist", $searchArtist)
                Button("Search", action: search).controlSize(.large).disabled(searchTitle.isEmpty || searching != nil)
            }
            .padding(.horizontal, 24)

            if !matches.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 6) { ForEach(matches) { match in result(match) } }.padding(.horizontal, 24).padding(.bottom, 12)
                }
                HStack(spacing: 8) {
                    if searching != nil { ProgressView().controlSize(.mini) }
                    Text(searching != nil ? "Still searching…" : "Lyrics from NetEase and lyrics.ovh stay until you quit Lyps, and can't be published.")
                }
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.bottom, 14)
            } else if searching != nil {
                ProgressView("Searching LRCLIB, NetEase and lyrics.ovh…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("No Results", systemImage: "magnifyingglass")
                } description: {
                    Text("Try a simpler title, or find the words on the web and paste them.")
                } actions: {
                    Button("Search the Web", action: searchWeb).controlSize(.large)
                    Button("Paste Lyrics…", action: startPasting).controlSize(.large)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func field(_ name: String, _ text: Binding<String>) -> some View {
        TextField(name, text: text).textFieldStyle(.plain).onSubmit(search)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.white.opacity(0.12), in: .capsule)
    }

    private func result(_ match: LyricsMatch) -> some View {
        Button { pick(match) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(match.title).fontWeight(.medium).lineLimit(1)
                    Text([match.artist, match.duration.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    if !match.preview.isEmpty { Text("“\(match.preview)”").font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Label(match.lyrics.synced.isEmpty ? "Text only" : "Synced", systemImage: match.lyrics.synced.isEmpty ? "text.alignleft" : "waveform")
                        .font(.callout).foregroundStyle(match.lyrics.synced.isEmpty ? .secondary : .primary)
                    Text(match.lyrics.source ?? "LRCLIB").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.white.opacity(0.08), in: .rect(cornerRadius: 12))
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .help("Use these lyrics")
    }

    private func startFinding() {
        guard let track = enter(.find) else { return }
        let name = TitleCleaner.readings(title: track.title, artist: track.artist)[0]
        (searchTitle, searchArtist) = name
        search()
    }

    private func search() {
        let (title, artist) = (searchTitle, searchArtist)
        guard !title.isEmpty else { return }
        problem = nil
        matches = []
        searching?.cancel()
        searching = Task {
            do {
                try await model.findLyrics(title: title, artist: artist) { if !Task.isCancelled { matches = $0 } }
                guard !Task.isCancelled else { return }
            } catch {
                guard !Task.isCancelled else { return }
                problem = "Not every site answered, so there may be more. Try again in a moment."
            }
            searching = nil
        }
    }

    private func pick(_ match: LyricsMatch) {
        guard let song else { return }
        do {
            try model.use(match, for: song)
            leave()
        } catch {
            problem = "Couldn't use these lyrics: \(error.localizedDescription)"
        }
    }

    private func searchWeb() {
        var url = URLComponents(string: "https://www.google.com/search")!
        url.queryItems = [URLQueryItem(name: "q", value: "\(searchTitle) \(searchArtist) lyrics")]
        if let url = url.url { NSWorkspace.shared.open(url) }
    }

    // MARK: Editing: add, break and change lines

    private var editing: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $draft)
                .font(.title3)
                .lineSpacing(5)
                .scrollContentBackground(.hidden)
                .focused($writing)
                .onAppear { writing = draft.isEmpty }
                .padding(12)
                .background(.black.opacity(0.25), in: .rect(cornerRadius: 14))
                .overlay {
                    if draft.isEmpty {
                        VStack(spacing: 12) {
                            Text("Type the lyrics, one line each").foregroundStyle(.secondary)
                            Button("Paste", systemImage: "doc.on.clipboard") {
                                draft = NSPasteboard.general.string(forType: .string) ?? ""
                            }
                            .controlSize(.large)
                        }
                    }
                }
            Text("Times like [01:23.45] are optional. A line without one gets an estimate between its neighbors; with none at all, you can time them by tapping after saving.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24).padding(.bottom, 18)
    }

    private func startEditing() {
        guard enter(.edit) != nil else { return }
        draft = LyricsText.editable(model.effectiveLyrics)
        isFromWeb = false
    }

    /// After a search that found nothing.
    private func startPasting() {
        draft = ""
        isFromWeb = true
        problem = nil
        mode = .edit
    }

    private func saveEdit() {
        guard let song else { return }
        var (lyrics, estimated) = LyricsText.parse(draft)
        lyrics.source = isFromWeb ? "a website" : model.track == song ? model.lyricsSource : nil
        do {
            try model.saveLyrics(lyrics, for: song)
            leave()
            notice = estimated > 0
                ? "\(estimated) \(estimated == 1 ? "line got an estimated time" : "lines got estimated times"). Check them while the song plays, or time them by tapping."
                : nil
        } catch {
            problem = "Couldn't save the lyrics: \(error.localizedDescription)"
        }
    }

    // MARK: Timing by tapping

    private func timing(_ session: TimingSession) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(session.lines.indices, id: \.self) { i in
                            line(session.lines[i], stamp: i < session.times.count ? Self.clock(session.times[i]) : "",
                                 emphasis: i == session.next ? 1 : 0.4)
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 24)
                }
                .onChange(of: session.next) { _, next in
                    withAnimation { proxy.scrollTo(min(next, session.lines.count - 1), anchor: .center) }
                }
            }
            HStack(spacing: 10) {
                Button("Undo", systemImage: "arrow.uturn.backward", action: undo).disabled(session.times.isEmpty)
                Text("Play from the start, and press Space as each line begins").foregroundStyle(.secondary)
                Spacer()
                Text("\(session.times.count) of \(session.lines.count)").monospacedDigit().foregroundStyle(.secondary)
                Button("Tap", action: tap).disabled(session.isComplete)
            }
            .buttonStyle(.glass)
            .font(.callout)
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
    }

    private func startTiming() {
        let lyrics = model.effectiveLyrics
        let lines = lyrics.synced.isEmpty ? lyrics.plain : lyrics.synced.map(\.text).filter { !$0.isEmpty }
        guard !lines.isEmpty, let track = enter(.time) else { return }
        session = TimingSession(track: track, lines: lines, source: lyrics.source)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch Int(event.keyCode) {
            case kVK_Space: tap()
            case kVK_Delete: undo()
            // Esc only leaves before anything is tapped, so a stray key can't throw work away.
            case kVK_Escape where session?.times.isEmpty == true: leave()
            default: return event
            }
            return nil
        }
    }

    private func tap() {
        guard var current = session else { return }
        guard model.track?.title == current.track.title, model.track?.artist == current.track.artist else {
            problem = "The song changed. Play \"\(current.track.title)\" again to keep timing it."
            return NSSound.beep()
        }
        guard model.isPlaying else {
            problem = "Play the song to time its lyrics."
            return NSSound.beep()
        }
        if current.tap(at: model.playbackPosition) {
            problem = nil
        } else {
            NSSound.beep()
        }
        session = current
    }

    private func undo() {
        session?.undo()
        problem = nil
    }

    private func saveTiming() {
        guard let current = session, current.isComplete else { return }
        do {
            try model.saveTiming(current)
            leave()
        } catch {
            problem = "Couldn't save the timing: \(error.localizedDescription)"
        }
    }

    // MARK: Starting over and publishing

    private func startOver() {
        do {
            try model.startOver()
            notice = nil
        } catch {
            problem = "Couldn't delete your version: \(error.localizedDescription)"
        }
    }

    private func publish() {
        guard let track = model.track, model.canPublish else { return }
        let lyrics = model.effectiveLyrics
        problem = nil
        notice = "Publishing… LRCLIB first has this Mac solve a short anti-spam check, which can take a minute."
        publishing = Task {
            do {
                try await LRCLIBPublisher.publish(lyrics, for: track)
                notice = "Published to LRCLIB. Other apps that use LRCLIB can find these lyrics now."
            } catch is CancellationError {
                notice = nil
            } catch {
                notice = nil
                problem = "Couldn't publish: \(error.localizedDescription)"
            }
            publishing = nil
        }
    }

    private func cancelPublishing() {
        publishing?.cancel()
        publishing = nil
        notice = nil
    }
}
