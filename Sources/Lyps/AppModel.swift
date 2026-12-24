import AppKit
import CoreImage
import os
import SwiftUI

/// Read with: /usr/bin/log show --last 1d --predicate 'subsystem == "app.lyps.Lyps"'. Song names are
/// hashed. What explains a missing badge or a loud ad is logged at notice level, which macOS keeps.
private let log = Logger(subsystem: "app.lyps.Lyps", category: "playback")

@Observable
@MainActor
final class AppModel {
    enum LyricsStatus { case loading, found, plain, unavailable }

    let settings: Settings
    let bridge = NowPlayingBridge()
    private let spotifyMute = SpotifyMute()
    @ObservationIgnored private lazy var lastAdMute = settings.adMute
    @ObservationIgnored private lazy var adMuter = AdMuter(
        mute: { [weak self] in
            guard let self else { return }
            switch self.settings.adMute {
            case .off: break
            case .system: SystemMute.mute()
            case .app: self.spotifyMute.mute(failed: self.muteEverythingInstead)
            }
        },
        unmute: { [weak self] in
            self?.spotifyMute.unmute()
            SystemMute.unmute()
        })

    private(set) var track: Track?
    private(set) var status = LyricsStatus.loading
    private(set) var lines: [LyricLine] = []
    /// Unsynced lyrics, shown in the Lyrics window and timed there by hand.
    private(set) var plainLines: [String] = []
    /// True when the lyrics are the user's own: timed or edited on this Mac.
    private(set) var isMine = false
    /// Where the words came from, if not LRCLIB or the user. Those can't be published.
    private(set) var lyricsSource: String?
    /// The last lookup couldn't reach LRCLIB; it's being tried again.
    private(set) var isOffline = false

    var canPublish: Bool { isMine && lyricsSource == nil }

    /// The lyrics as they play, with any timing nudge built into the times.
    var effectiveLyrics: Lyrics {
        Lyrics(synced: lines.map { LyricLine(time: $0.time + timingOffset, text: $0.text) }, plain: plainLines, source: lyricsSource)
    }
    /// Line being sung; -1 before the first line.
    private(set) var lineIndex = -1
    private(set) var artwork: NSImage?
    private(set) var tint = Color.clear
    private(set) var isVisible = false
    private(set) var bridgeHealthy = true
    private(set) var timingOffset: TimeInterval = 0
    /// Brief confirmation shown on the island after a nudge.
    private(set) var nudgeLabel: String?

    @ObservationIgnored var onVisibilityChange: (Bool) -> Void = { _ in }
    @ObservationIgnored var onOpenLyrics: () -> Void = {}

    var playbackPosition: TimeInterval { state.position() }
    var isPlaying: Bool { state.isPlaying }

    /// nil follows the automatic rules; true or false is the user's own choice via the shortcut.
    /// Hiding lasts for that song: the next one shows again.
    private var manual: Bool?
    private var hiddenSong: Track?
    private var idleHidden = false
    private var noLyricsExpired = false
    private var players = Players()
    /// The chosen player's state, which is what Lyps acts on.
    private var state = PlaybackState()
    private var silentState: PlaybackState?
    private var silentResume: SilentResume?
    private var audioWatch: Timer?
    /// When Telegram's audio was first seen after the voice, so a brief blip doesn't count.
    private var audioOnSince: Date?
    private var audioOffSince: Date?
    private var artworkSource: String?
    private var telegramSong: Track?
    private var telegramArtwork: String?
    private var telegramPosition: TimeInterval = 0
    private var telegramRate: Double = 1
    /// The song as Telegram last reported it; nil once it reports anything else.
    private var telegramReport: PlaybackState?
    private var telegramSongLastPlayed: Date?
    private var spotifyAds = SpotifyAds()
    private var lookup: Task<Void, Never>?
    private var lineTimer: DispatchWorkItem?
    private var hideTimer: DispatchWorkItem?
    private var nudgeLabelTimer: DispatchWorkItem?
    /// Lyrics from other sources, forgotten when Lyps quits.
    private var borrowed: [Track: Lyrics] = [:]
    private let timedByUser = LyricsCache.timedByUser
    private let lrclib = LRCLIB()
    private let otherSources = OtherSources()
    private let cache = LyricsCache.standard

    private static let pauseLinger: TimeInterval = 6
    private static let noLyricsLinger: TimeInterval = 4

    init(settings: Settings) {
        self.settings = settings
        bridge.onPlayers = { [weak self] reported in
            guard let self else { return }
            self.players.update(reported)
            self.spotifyAds.report(self.players[.spotify])
            self.updateAdMute()
            self.refresh()
        }
        bridge.onHealthChange = { [weak self] healthy in self?.bridgeHealthy = healthy }
        // Without deliverImmediately, macOS holds these back while Lyps isn't the active app.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(spotifyAnnounced), name: SpotifyAnnouncement.name, object: nil,
            suspensionBehavior: .deliverImmediately)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appQuit), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        SystemMute.onOutputChange { [weak self] in self?.updateAdMute() }
        askForAudioPermission()
        if settings.enabled { bridge.start() }
    }

    // MARK: Commands

    func toggleShown() {
        if isVisible {
            manual = false
            hiddenSong = track
        } else {
            manual = settings.autoShow ? nil : true
            idleHidden = false
            noLyricsExpired = false
        }
        updateVisibility()
    }

    func togglePower() {
        settings.enabled.toggle()
    }

    /// Ignored unless the lyrics are on screen, so a stray keypress can't shift timing unseen.
    var canNudge: Bool { isVisible && status == .found }

    /// From the Lyrics window, where the lyrics are in view even if the island is hidden.
    func adjustTiming(by change: TimeInterval) {
        guard status == .found else { return }
        applyTimingOffset(TimingNudge.adjusted(timingOffset, by: change))
    }

    func nudge(by change: TimeInterval) {
        guard canNudge else { return }
        applyTimingOffset(TimingNudge.adjusted(timingOffset, by: change))
    }

    func resetTiming() {
        guard canNudge else { return }
        applyTimingOffset(0)
    }

    private func applyTimingOffset(_ offset: TimeInterval) {
        guard let track else { return }
        timingOffset = offset
        settings.setTimingOffset(offset, for: track)
        syncLine()

        nudgeLabel = TimingNudge.label(offset)
        nudgeLabelTimer?.cancel()
        let timer = DispatchWorkItem { [weak self] in self?.nudgeLabel = nil }
        nudgeLabelTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: timer)
    }

    // MARK: Ads

    @objc private func spotifyAnnounced(_ note: Notification) {
        guard settings.enabled else { return }
        spotifyAds.announce(SpotifyAnnouncement(note.userInfo))
        updateAdMute()
        refresh()
    }

    @objc private func appQuit(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard let id = app?.bundleIdentifier, Source(bundleID: id) == .spotify else { return }
        spotifyAds.announce(nil)
        updateAdMute()
    }

    private func updateAdMute() {
        let adPlaying = settings.enabled && settings.adMute != .off && spotifyAds.adPlaying
        if adPlaying != adMuter.isMuted { log.notice("spotify: ad \(adPlaying ? "started" : "ended", privacy: .public)") }
        adMuter.update(adPlaying: adPlaying)
        guard adMuter.isMuted else { return }
        // Keeps the mute on whatever output is current, if it changed mid-ad.
        if SystemMute.isActive { SystemMute.mute() }
        spotifyMute.followDefaultOutput(failed: muteEverythingInstead)
    }

    /// Muting only Spotify didn't work. By now the ad may have ended.
    private var muteEverythingInstead: @MainActor () -> Void {
        { [weak self] in if self?.adMuter.isMuted == true { SystemMute.mute() } }
    }

    private func askForAudioPermission() {
        guard AdMuteMode.needsPrompt(mode: settings.adMute, askedFor: settings.audioPermissionVersion, version: Updates.currentVersion) else { return }
        settings.audioPermissionVersion = Updates.currentVersion
        spotifyMute.requestPermission()
    }

    /// Gives sound back now: on quit, and when ad muting is turned off.
    func releaseAdMute() {
        adMuter.release()
    }

    /// Settings changed: sources, the master switch, and so on.
    func settingsChanged() {
        if settings.adMute != lastAdMute || !settings.enabled {
            // Switching modes mid-ad moves the mute over to the new mode now.
            adMuter.release()
            lastAdMute = settings.adMute
            askForAudioPermission()
        }
        if settings.enabled {
            bridge.start()
        } else {
            bridge.stop()
            players = Players()
            spotifyAds = SpotifyAds()
            endSilentResume()
        }
        updateAdMute()
        refresh()
    }

    // MARK: Playback

    private func refresh() {
        guard settings.enabled else { return clearTrack() }
        followTelegramAfterVoice()
        var songs: [Source: PlaybackState] = [:]
        if settings.spotify { songs[.spotify] = spotifySong() }
        if settings.telegram { songs[.telegram] = telegramSongNow() }
        guard let (source, chosen) = players.choose(from: songs) else { return clearTrack() }
        state = chosen
        let song = state.track

        if track?.title != song.title || track?.artist != song.artist {
            // A song picked while paused isn't playing yet, so there's nothing to show.
            guard state.isPlaying else { return clearTrack() }
            log.notice("new song \(song.title, privacy: .private(mask: .hash)) from \(source.rawValue, privacy: .public)")
            if manual == false, hiddenSong?.title != song.title || hiddenSong?.artist != song.artist { manual = nil }
            begin(song)
        } else if track?.duration == 0, song.duration > 0 {
            // Players can name a song before they know its length, which picks the right version.
            begin(song)
        } else if song.duration > 0 {
            track?.duration = song.duration
        }

        updateArtwork(state.artworkBase64)
        syncLine()
        updateIdleTimer()
        updateVisibility()
    }

    private func spotifySong() -> PlaybackState? {
        guard let reported = players[.spotify], !spotifyAds.isAd, !reported.title.isEmpty else { return nil }
        return reported
    }

    /// What Telegram is playing if it's a song; nil for a voice message or nothing.
    private func telegramSongNow() -> PlaybackState? {
        if let silentState { return silentState }
        if let last = telegramReport, last.isPlaying {
            telegramSongLastPlayed = Date()
            telegramPosition = last.position()
        }
        telegramReport = nil
        guard let reported = players[.telegram] else { return nil }

        if Privacy.isVoiceMessage(title: reported.title, artist: reported.artist) {
            if reported.isPlaying, silentResume == nil, let telegramSong,
               TelegramResume.voiceInterrupted(songLastPlayed: telegramSongLastPlayed) {
                // Telegram may resume the song without saying so.
                silentResume = SilentResume(song: telegramSong, artwork: telegramArtwork, rate: telegramRate, pausedAt: telegramPosition)
                log.notice("telegram: voice paused the song at \(self.telegramPosition, privacy: .public)s; watching for it to resume")
            }
            return nil
        }
        if let resumed = TelegramResume.song(title: reported.title, position: reported.position(), remembered: telegramSong, pausedAt: telegramPosition) {
            // What's reported now may still be the voice sender's picture.
            return reported.showing(resumed, artwork: telegramArtwork)
        }
        guard !reported.title.isEmpty else { return nil }
        telegramSong = reported.track
        telegramArtwork = reported.artworkBase64
        telegramPosition = reported.position()
        telegramReport = reported
        if reported.isPlaying { telegramRate = reported.rate }
        return reported
    }

    // MARK: Telegram resuming silently after a voice message

    /// Decides, on each update, whether Telegram's audio is the only sign of the song.
    private func followTelegramAfterVoice() {
        guard var resume = silentResume, settings.telegram else { return endSilentResume() }
        let reported = players[.telegram] ?? PlaybackState()
        let voice = Privacy.isVoiceMessage(title: reported.title, artist: reported.artist)
        let resumedWithoutTitle = TelegramResume.song(
            title: reported.title, position: reported.position(), remembered: telegramSong, pausedAt: telegramPosition) != nil
        if (!voice && !reported.title.isEmpty && reported.isPlaying) || resumedWithoutTitle {
            log.info("telegram: reporting a song again; silent resume no longer needed")
            return endSilentResume()
        }
        if voice, reported.isPlaying {
            // A voice message is playing, which is Telegram audio too. The song stays paused.
            if resume.isPlaying {
                resume.pause(at: Date())
                silentResume = resume
                silentState = nil
                telegramPosition = resume.position
            }
            stopAudioWatch()
            return
        }
        // A finished voice reported with a position longer than itself is showing the song's position.
        if voice, !resume.isPlaying, reported.duration > 0, reported.position() > reported.duration + 1 {
            resume.correct(pausedAt: reported.position())
            silentResume = resume
            telegramPosition = resume.position
            log.info("telegram: song will resume at \(resume.position, privacy: .public)s, as reported")
        }
        startAudioWatch()
    }

    private func startAudioWatch() {
        guard audioWatch == nil else { return }
        audioOnSince = nil
        audioOffSince = nil
        audioWatch = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkTelegramAudio() }
        }
    }

    private func stopAudioWatch() {
        audioWatch?.invalidate()
        audioWatch = nil
        audioOnSince = nil
    }

    private func endSilentResume() {
        stopAudioWatch()
        guard silentResume != nil else { return }
        silentResume = nil
        silentState = nil
    }

    private func checkTelegramAudio() {
        guard var resume = silentResume else { return stopAudioWatch() }
        let now = Date()
        let silentFor = audioOffSince.map { now.timeIntervalSince($0) } ?? 0
        guard TelegramAudio.isRunning, silentFor < resume.patience else {
            log.info("telegram: quit, or silent too long; silent resume no longer needed")
            endSilentResume()
            return refresh()
        }
        let wasPlaying = resume.isPlaying
        if TelegramAudio.isPlaying() {
            audioOffSince = nil
            let since = audioOnSince ?? now
            audioOnSince = since
            // Needs a full second of sound, so a voice message's tail isn't taken for the song.
            if !resume.isPlaying, now.timeIntervalSince(since) >= 1 {
                resume.play(since: since)
                log.notice("telegram: song resumed silently at \(resume.position, privacy: .public)s")
            }
        } else {
            audioOnSince = nil
            if audioOffSince == nil { audioOffSince = now }
            if resume.isPlaying {
                resume.pause(at: now)
                log.info("telegram: silent song paused at \(resume.position, privacy: .public)s")
            }
        }

        if resume.isFinished(at: now) {
            log.info("telegram: silent song reached its end")
            endSilentResume()
            refresh()
        } else if resume.isPlaying != wasPlaying {
            silentResume = resume
            silentState = resume.reported
            telegramPosition = resume.position(at: now)
            refresh()
        }
    }

    private func clearTrack() {
        lookup?.cancel()
        lineTimer?.cancel()
        hideTimer?.cancel()
        track = nil
        lines = []
        plainLines = []
        isMine = false
        lyricsSource = nil
        lineIndex = -1
        updateVisibility()
    }

    private func begin(_ newTrack: Track) {
        track = newTrack
        lines = []
        plainLines = []
        isMine = false
        lyricsSource = nil
        isOffline = false
        lineIndex = -1
        status = .loading
        timingOffset = settings.timingOffset(for: newTrack)
        nudgeLabelTimer?.cancel()
        nudgeLabel = nil
        noLyricsExpired = false
        idleHidden = !state.isPlaying

        lookup?.cancel()
        lookup = Task { [weak self] in
            guard let self else { return }
            var wait = 2.0
            while !Task.isCancelled {
                do {
                    let (found, mine) = try await self.lyrics(for: newTrack)
                    guard !Task.isCancelled else { return }
                    log.notice("lyrics: \(found.synced.count, privacy: .public) synced, \(found.plain.count, privacy: .public) plain lines from \(mine ? "you" : found.source ?? "LRCLIB", privacy: .public) for \(newTrack.title, privacy: .private(mask: .hash))")
                    return self.show(found, mine: mine)
                } catch {
                    guard !Task.isCancelled else { return }
                    // Not the same as having no lyrics, so it keeps trying for as long as the song is on.
                    log.error("lyrics: lookup failed, trying again in \(wait, privacy: .public)s: \(error.localizedDescription, privacy: .public)")
                    self.isOffline = true
                    try? await Task.sleep(for: .seconds(wait))
                    wait = min(wait * 2, 30)
                }
            }
        }
    }

    private func show(_ lyrics: Lyrics, mine: Bool) {
        lines = lyrics.synced
        plainLines = lyrics.plain
        isMine = mine
        lyricsSource = lyrics.source
        isOffline = false
        status = !lyrics.synced.isEmpty ? .found : !lyrics.plain.isEmpty ? .plain : .unavailable
        noLyricsExpired = false
        lineIndex = -1
        syncLine()
        updateIdleTimer()
        updateVisibility()
    }

    private func lyrics(for track: Track) async throws -> (Lyrics, mine: Bool) {
        if let mine = timedByUser.load(track) { return (mine, true) }
        if let picked = borrowed[track] { return (picked, false) }
        if let cached = cache.load(track) { return (cached, false) }
        let found = try await lrclib.lyrics(for: track)
        if !found.synced.isEmpty {
            try? cache.save(found, for: track)
        } else if settings.otherSources, let other = try? await otherSources.best(for: track),
                  found.isEmpty || !other.synced.isEmpty {
            borrowed[track] = other
            return (other, false)
        }
        return (found, false)
    }

    // MARK: Finding lyrics by hand

    /// Searches LRCLIB and the other sources, and reports what's found so far as each one answers:
    /// a slow site must not hold up the others. Throws if one failed and the rest found nothing.
    func findLyrics(title: String, artist: String, found: ([LyricsMatch]) -> Void) async throws {
        let wanted = Track(title: title, artist: artist, duration: track?.duration ?? 0)
        var matches: [LyricsMatch] = []
        var failure: Error?
        await withTaskGroup(of: Result<[LyricsMatch], Error>.self) { [lrclib, otherSources] group in
            group.addTask { await Result.of { try await lrclib.matches(title: title, artist: artist) } }
            group.addTask { await Result.of { try await otherSources.search(title: title, artist: artist) } }
            for await result in group {
                switch result {
                case .success(let more):
                    matches = LyricsMatch.ranked(matches + more, for: wanted)
                    if !matches.isEmpty { found(matches) }
                case .failure(let error): failure = error
                }
            }
        }
        if matches.isEmpty, let failure { throw failure }
        found(matches)
    }

    /// Shows the lyrics the user picked. LRCLIB's are open, so they're cached; others last until Lyps quits.
    func use(_ match: LyricsMatch, for song: Track) throws {
        try timedByUser.remove(song)
        if match.lyrics.source == nil {
            borrowed[song] = nil
            try cache.save(match.lyrics, for: song)
        } else {
            borrowed[song] = match.lyrics
        }
        settings.setTimingOffset(0, for: song)
        guard isPlaying(song) else { return }
        lookup?.cancel()
        timingOffset = 0
        show(match.lyrics, mine: false)
    }

    private func isPlaying(_ song: Track) -> Bool { track?.title == song.title && track?.artist == song.artist }

    /// Keeps lyrics the user timed by hand.
    func saveTiming(_ session: TimingSession) throws {
        try saveLyrics(Lyrics(synced: session.result, plain: session.lines, source: session.source), for: session.track)
    }

    /// Keeps the user's own version of a song's lyrics, and shows it now if that song is playing.
    /// Its times are what plays, so any old nudge is cleared rather than applied twice.
    func saveLyrics(_ lyrics: Lyrics, for song: Track) throws {
        try timedByUser.save(lyrics, for: song)
        settings.setTimingOffset(0, for: song)
        guard isPlaying(song) else { return }
        lookup?.cancel()
        timingOffset = 0
        show(lyrics, mine: true)
    }

    /// Drops the user's own version of the playing song and anything they picked for it, and looks
    /// its lyrics up again.
    func startOver() throws {
        guard let track else { return }
        try timedByUser.remove(track)
        try cache.remove(track)
        borrowed[track] = nil
        begin(track)
    }

    /// Sets the current line and wakes exactly when the next one is due, so nothing polls.
    private func syncLine() {
        lineTimer?.cancel()
        guard !lines.isEmpty else { return }
        let position = state.position() - timingOffset
        let index = LRC.index(in: lines, at: position) ?? -1
        if index != lineIndex { lineIndex = index }

        guard state.isPlaying, index + 1 < lines.count else { return }
        let delay = max((lines[index + 1].time - position) / state.rate, 0.01)
        let timer = DispatchWorkItem { [weak self] in self?.syncLine() }
        lineTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: timer)
    }

    /// Hides after a pause, or shortly after learning a song has no synced lyrics.
    private func updateIdleTimer() {
        hideTimer?.cancel()
        if state.isPlaying { idleHidden = false }

        let paused = !state.isPlaying
        let noLyrics = status == .unavailable
        guard paused || noLyrics, !idleHidden, !noLyricsExpired else { return }

        let timer = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if noLyrics { self.noLyricsExpired = true }
            if paused { self.idleHidden = true }
            self.updateVisibility()
        }
        hideTimer = timer
        let delay = noLyrics ? Self.noLyricsLinger : Self.pauseLinger
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: timer)
    }

    private func updateVisibility() {
        let automatic = settings.autoShow && !idleHidden && !noLyricsExpired
        let wanted = settings.enabled && track != nil && (manual ?? automatic)
        guard wanted != isVisible else { return }
        isVisible = wanted
        log.notice("island \(wanted ? "shown" : "hidden", privacy: .public) track=\(self.track != nil, privacy: .public) manual=\(String(describing: self.manual), privacy: .public) idle=\(self.idleHidden, privacy: .public) noLyricsExpired=\(self.noLyricsExpired, privacy: .public)")
        onVisibilityChange(wanted)
    }

    // MARK: Artwork

    private func updateArtwork(_ source: String?) {
        guard source != artworkSource else { return }
        artworkSource = source
        artwork = source.flatMap { Data(base64Encoded: $0) }.flatMap(NSImage.init(data:))
        tint = artwork.flatMap(Self.averageColor) ?? .clear
    }

    private static func averageColor(of image: NSImage) -> Color? {
        guard let data = image.tiffRepresentation, let input = CIImage(data: data),
              let filter = CIFilter(name: "CIAreaAverage", parameters: [
                  kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent),
              ]), let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(output, toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return Color(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
    }
}
