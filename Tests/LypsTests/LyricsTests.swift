import AppKit
import Testing
@testable import Lyps

@Suite struct LRCParsing {
    @Test func parsesTimesAndText() {
        let lines = LRC.parse("[00:13.13] Yeah\n[01:02.5]Second\nnot a lyric\n")
        #expect(lines.count == 2)
        #expect(abs(lines[0].time - 13.13) < 0.001)
        #expect(lines[0].text == "Yeah")
        #expect(abs(lines[1].time - 62.5) < 0.001)
    }

    @Test func expandsRepeatedTimestampsInOrder() {
        let lines = LRC.parse("[00:30.00][00:10.00]Chorus\n[00:20.00]Verse")
        #expect(lines.map(\.text) == ["Chorus", "Verse", "Chorus"])
        #expect(lines.map(\.time) == [10, 20, 30])
    }

    @Test func keepsBlankAndMusicLines() {
        #expect(LRC.parse("[00:01.00]\n[00:02.00] ♪").map(\.text) == ["", "♪"])
    }

    @Test func findsCurrentLine() {
        let lines = [LyricLine(time: 10, text: "a"), LyricLine(time: 20, text: "b"), LyricLine(time: 30, text: "c")]
        #expect(LRC.index(in: lines, at: 5) == nil)
        #expect(LRC.index(in: lines, at: 10) == 0)
        #expect(LRC.index(in: lines, at: 19.99) == 0)
        #expect(LRC.index(in: lines, at: 20) == 1)
        #expect(LRC.index(in: lines, at: 999) == 2)
        #expect(LRC.index(in: [], at: 5) == nil)
    }
}

@Suite struct TitleCleaning {
    private func likeliest(_ title: String, _ artist: String = "") -> [String] {
        let name = TitleCleaner.readings(title: title, artist: artist)[0]
        return [name.title, name.artist]
    }

    @Test func untaggedTelegramFiles() {
        #expect(likeliest("Some Artist - Some Song (Official Audio).mp3") == ["Some Song", "Some Artist"])
        #expect(likeliest("Daft_Punk - One_More_Time.mp3") == ["One More Time", "Daft Punk"])
        #expect(likeliest("شجریان - مرغ سحر [Official Audio]") == ["مرغ سحر", "شجریان"])
        #expect(likeliest("01. Some Artist - Some Song.flac") == ["Some Song", "Some Artist"])
    }

    @Test func eitherOrderOfArtistAndSongIsTried() {
        let readings = TitleCleaner.readings(title: "Jojo - Winona Oak", artist: "")
        #expect(readings.map(\.title) == ["Winona Oak", "Jojo"])
        #expect(readings.map(\.artist) == ["Jojo", "Winona Oak"])
        // A tagged artist settles which is which.
        #expect(likeliest("Jojo - Winona Oak", "Winona Oak") == ["Jojo", "Winona Oak"])
        #expect(likeliest("Winona Oak - Jojo", "Winona Oak") == ["Jojo", "Winona Oak"])
    }

    // This was read as the song "Remastered 2011" by "Song".
    @Test func spotifysVersionNotesAreNotTheSong() {
        #expect(likeliest("Here Comes The Sun - Remastered 2009", "The Beatles") == ["Here Comes The Sun", "The Beatles"])
    }

    @Test func channelSignaturesAreDropped() {
        #expect(likeliest("Some Song | @some_channel", "Some Artist") == ["Some Song", "Some Artist"])
        #expect(likeliest("Some Song", "t.me/some_channel Some Artist") == ["Some Song", "Some Artist"])
        // Nothing else to go by, so it stays.
        #expect(likeliest("Some Song", "@some_channel") == ["Some Song", "@some_channel"])
    }

    @Test func leavesMeaningfulBracketsAndNumbersAlone() {
        #expect(likeliest("Song (Acoustic)", "A") == ["Song (Acoustic)", "A"])
        #expect(likeliest("99 Problems", "Jay-Z") == ["99 Problems", "Jay-Z"])
        #expect(likeliest("22", "Taylor Swift") == ["22", "Taylor Swift"])
    }
}

@Suite struct TelegramPrivacy {
    @Test(arguments: [
        ("today at 14:02", "Sara"),
        ("yesterday at 2:02 PM", "You"),
        ("12 March 2026 at 10:00", "Ali"),
        ("امروز، ساعت ۱۴:۰۲", "سارا"),
        ("aujourd’hui à 14 h 02", "Sara"),
        ("Sara", "Voice Message"), // Telegram for macOS puts the sender in the title
        ("Ali", "Video message"),
        ("Voice message", ""), ("Video message", ""), ("Audio", ""),
    ])
    func refusesVoiceMessages(title: String, artist: String) {
        #expect(Privacy.isVoiceMessage(title: title, artist: artist))
    }

    // Songs without a performer tag, common on Telegram, used to be taken for voice messages.
    @Test(arguments: [
        ("Blinding Lights", "The Weeknd"), ("Blinding Lights", ""), ("مرغ سحر", ""),
        ("track01.mp3", ""), ("Daft Punk - One More Time", ""), ("12:51", "The Strokes"),
        ("recording 2026-03-12 14.02.mp3", "Me"),
    ])
    func allowsSongs(title: String, artist: String) {
        #expect(!Privacy.isVoiceMessage(title: title, artist: artist))
    }
}

@Suite struct Direction {
    @Test func detectsScript() {
        #expect(isRightToLeft("مرغ سحر"))
        #expect(isRightToLeft("♪ שלום"))
        #expect(!isRightToLeft("Hello"))
        #expect(!isRightToLeft("♪"))
    }
}

@Suite struct SearchRanking {
    private func record(_ name: String, _ artist: String = "The Weeknd", _ duration: Double? = 200, synced: String? = "[00:01.00]x", instrumental: Bool = false) -> LRCLIBRecord {
        LRCLIBRecord(trackName: name, artistName: artist, duration: duration, instrumental: instrumental, syncedLyrics: synced)
    }
    private let track = Track(title: "Blinding Lights", artist: "The Weeknd", duration: 200)

    @Test func picksClosestDuration() {
        let best = Matching.best([record("Blinding Lights", "The Weeknd", 204), record("Blinding Lights", "Weeknd", 201)], track: track)
        #expect(best?.artistName == "Weeknd")
    }

    @Test func rejectsWrongSongsAndUnsynced() {
        #expect(Matching.best([record("Save Your Tears")], track: track) == nil)
        #expect(Matching.best([record("Blinding Lights", synced: nil)], track: track) == nil)
        #expect(Matching.best([record("Blinding Lights", synced: "")], track: track) == nil)
        #expect(Matching.best([record("Blinding Lights", instrumental: true)], track: track) == nil)
        #expect(Matching.best([record("Blinding Lights", "X", 263)], track: track) == nil)
    }

    @Test func unknownDurationRequiresArtist() {
        let unknown = Track(title: "Blinding Lights", artist: "The Weeknd")
        #expect(Matching.best([record("Blinding Lights", "Someone Else")], track: unknown) == nil)
        #expect(Matching.best([record("Blinding Lights")], track: unknown) != nil)
    }

    @Test func theRightArtistBeatsACloserLength() {
        let best = Matching.best([record("Blinding Lights", "Karaoke Band", 200), record("Blinding Lights", "The Weeknd", 203)], track: track)
        #expect(best?.artistName == "The Weeknd")
    }

    // The artist used to be ignored whenever the length was known, so any namesake would do.
    @Test func aNamesakeBySomeoneElseIsRefused() {
        #expect(Matching.best([record("Blinding Lights", "Someone Else", 204)], track: track) == nil)
        #expect(Matching.best([record("Blinding Lights", "ویکند", 201)], track: track) != nil) // same song, other script
        #expect(Matching.best([record("Lights", "Someone Else", 200)], track: track) == nil)
    }

    @Test func versionNotesDoNotHideTheSong() {
        let sun = Track(title: "Here Comes The Sun - Remastered 2009", artist: "The Beatles", duration: 185)
        #expect(Matching.best([record("Here Comes the Sun", "The Beatles", 186)], track: sun) != nil)
    }

    @Test func untaggedFilesMatchWhicheverWayRoundTheyAreNamed() {
        for title in ["The Weeknd - Blinding Lights.mp3", "Blinding Lights - The Weeknd"] {
            #expect(Matching.best([record("Blinding Lights")], track: Track(title: title, artist: "", duration: 200)) != nil)
        }
    }

    @Test func nonLatinTitleMatches() {
        let persian = Track(title: "مرغ سحر", artist: "شجریان", duration: 200)
        #expect(Matching.best([record("مرغ سحر", "شجریان")], track: persian) != nil)
    }
}

@Suite struct Playback {
    @Test func positionProjectsForwardOnlyWhilePlaying() {
        let now = Date()
        var fields: [String: Any] = ["playing": true, "elapsedTimeMicros": 5_000_000.0, "playbackRate": 1.0,
                                     "timestampEpochMicros": (now.timeIntervalSince1970 - 10) * 1_000_000]
        #expect(abs(PlaybackState(fields).position(at: now) - 15) < 0.01)
        fields["playing"] = false
        #expect(abs(PlaybackState(fields).position(at: now) - 5) < 0.01)
    }

    @Test func onlySpotifyAndTelegramAreSources() {
        #expect(Source(bundleID: "com.spotify.client") == .spotify)
        #expect(Source(bundleID: "com.tdesktop.Telegram") == .telegram)
        #expect(Source(bundleID: "ru.keepcoder.Telegram") == .telegram)
        #expect(Source(bundleID: "org.chromium.Chromium") == nil)
        #expect(Source(bundleID: "com.apple.Safari") == nil)
        #expect(Source.allCases == [.spotify, .telegram])
    }
}

@Suite struct Quarantine {
    @Test func clearsTheFlagThroughoutTheFolderOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inside = root.appendingPathComponent("Versions/A")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        let library = inside.appendingPathComponent("Library")
        let outside = root.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: outside) }
        try Data().write(to: library)
        try Data().write(to: outside)

        let flag = "0083;00000000;Safari;"
        func isFlagged(_ url: URL) -> Bool { getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) > 0 }
        for url in [root, library, outside] { setxattr(url.path, "com.apple.quarantine", flag, flag.utf8.count, 0, 0) }
        #expect(isFlagged(library))

        NowPlayingBridge.clearQuarantine(in: root)
        #expect(!isFlagged(root))
        #expect(!isFlagged(library))
        #expect(isFlagged(outside))
    }
}

@Suite struct TelegramResuming {
    private let song = Track(title: "Potk", artist: "A", duration: 168)

    // Positions below are from a real recording: the song paused at 5.4s for a voice message.
    @Test func resumingFromThePausePointContinuesTheSong() {
        #expect(TelegramResume.song(title: "", position: 5.6, remembered: song, pausedAt: 5.4) == song)
    }

    @Test func aReplayedVoiceMessageStartsNearZeroAndIsNotTheSong() {
        #expect(TelegramResume.song(title: "", position: 0.3, remembered: song, pausedAt: 5.4) == nil)
    }

    @Test func theGapBetweenTracksIsNotTheSong() {
        #expect(TelegramResume.song(title: "", position: 0.1, remembered: song, pausedAt: 4.1) == nil)
    }

    @Test func aRealTitleOrNothingRememberedDoesNotResume() {
        #expect(TelegramResume.song(title: "Other", position: 5.4, remembered: song, pausedAt: 5.4) == nil)
        #expect(TelegramResume.song(title: "", position: 5.4, remembered: nil, pausedAt: 5.4) == nil)
    }

    @Test func aSongPausedInItsFirstSecondsIsNotGuessed() {
        // A replayed voice also starts near zero, so a resume can't be told apart there.
        #expect(TelegramResume.song(title: "", position: 1.2, remembered: song, pausedAt: 1.0) == nil)
        #expect(TelegramResume.song(title: "", position: 0.3, remembered: song, pausedAt: 2.0) == nil)
    }

    // A song paused long before a voice message was paused by the user, and doesn't come back after it.
    @Test func onlyASongTheVoiceInterruptedIsExpectedBack() {
        let now = Date()
        #expect(TelegramResume.voiceInterrupted(songLastPlayed: now.addingTimeInterval(-1), now: now))
        #expect(!TelegramResume.voiceInterrupted(songLastPlayed: now.addingTimeInterval(-60), now: now))
        #expect(!TelegramResume.voiceInterrupted(songLastPlayed: nil, now: now))
    }

    @Test func aVoiceMessageNeverGetsRemembered() {
        #expect(TelegramResume.song(title: "today at 14:02", position: 3, remembered: song, pausedAt: 3) == nil)
    }
}

@Suite struct Nudge {
    @Test func stepsAndStopsAtTheLimit() {
        #expect(TimingNudge.adjusted(0, by: TimingNudge.step) == 0.25)
        #expect(TimingNudge.adjusted(0.25, by: -TimingNudge.step) == 0)
        #expect(TimingNudge.adjusted(30, by: TimingNudge.step) == 30)
        #expect(TimingNudge.adjusted(-30, by: -TimingNudge.step) == -30)
    }

    @Test func laterMeansLinesChangeLater() {
        let lines = [LyricLine(time: 10, text: "a"), LyricLine(time: 20, text: "b")]
        #expect(LRC.index(in: lines, at: 20) == 1)
        #expect(LRC.index(in: lines, at: 20 - 0.5) == 0)
        #expect(LRC.index(in: lines, at: 19.75 - (-0.5)) == 1)
    }

    @Test func sameSongSharesAKey() {
        let spotify = Track(title: "Jojo", artist: "Winona Oak", album: "A", duration: 204)
        let telegram = Track(title: "JOJO", artist: "winona oak", duration: 203)
        #expect(TimingNudge.key(for: spotify) == TimingNudge.key(for: telegram))
        #expect(TimingNudge.key(for: spotify) != TimingNudge.key(for: Track(title: "Jojo", artist: "Other")))
    }

    @Test func remembersPerSongAndForgetsAtZero() {
        let settings = Settings()
        let track = Track(title: "Lyps test \(UUID())", artist: "Nobody")
        #expect(settings.timingOffset(for: track) == 0)
        settings.setTimingOffset(0.75, for: track)
        #expect(settings.timingOffset(for: track) == 0.75)
        #expect(settings.timingOffset(for: Track(title: "Other", artist: "Nobody")) == 0)
        settings.setTimingOffset(0, for: track)
        #expect(settings.timingOffset(for: track) == 0)
    }

    @Test func labelsSayWhichWay() {
        #expect(TimingNudge.label(0.5) == "Lyrics 0.50s later")
        #expect(TimingNudge.label(-0.25) == "Lyrics 0.25s earlier")
        #expect(TimingNudge.label(0) == "Lyrics timing reset")
    }
}

@Suite struct Shortcuts {
    @Test func nudgeDefaults() {
        #expect(Shortcut.lyricsEarlier.menuKey == "[")
        #expect(Shortcut.lyricsLater.menuKey == "]")
        #expect(Shortcut.lyricsLater.menuModifiers == [.option])
    }

    @Test func defaultsShowInTheMenuColumn() {
        #expect(Shortcut.toggleLyrics.display == "⌥L")
        #expect(Shortcut.toggleLyrics.menuKey == "l")
        #expect(Shortcut.toggleLyrics.menuModifiers == [.option])
        #expect(Shortcut.togglePower.menuKey == "l")
        #expect(Shortcut.togglePower.menuModifiers == [.control, .shift, .command])
    }

    @Test func namedKeys() {
        #expect(Shortcut(keyCode: 49, modifiers: 0, display: "⌘Space").menuKey == " ")
        #expect(Shortcut(keyCode: 126, modifiers: 0, display: "⌃↑").menuKey == String(UnicodeScalar(NSUpArrowFunctionKey)!))
    }
}

@Suite struct Cache {
    @Test func roundTrips() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = LyricsCache(directory: dir)
        let track = Track(title: "A", artist: "B", duration: 10)
        #expect(cache.load(track) == nil)
        try cache.save(Lyrics(synced: [LyricLine(time: 1, text: "x")], plain: ["x"]), for: track)
        #expect(cache.load(track) == Lyrics(synced: [LyricLine(time: 1, text: "x")], plain: ["x"]))
        #expect(cache.load(Track(title: "A", artist: "C", duration: 10)) == nil)
    }
}

@Suite struct SilentResuming {
    // From a real recording: "Jojo" paused at 33.8s for a voice message, which was then closed.
    private let jojo = Track(title: "Jojo", artist: "Winona Oak", duration: 204)
    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func startsPausedAtThePausePoint() {
        let resume = SilentResume(song: jojo, artwork: nil, rate: 1, pausedAt: 33.8)
        #expect(!resume.isPlaying)
        #expect(resume.position(at: start.addingTimeInterval(60)) == 33.8)
        #expect(!resume.reported.isPlaying)
    }

    @Test func playsOnFromThePausePointAndPausesWhereItIs() {
        var resume = SilentResume(song: jojo, artwork: nil, rate: 1, pausedAt: 33.8)
        resume.play(since: start)
        #expect(abs(resume.position(at: start.addingTimeInterval(10)) - 43.8) < 0.001)
        resume.pause(at: start.addingTimeInterval(10))
        #expect(abs(resume.position(at: start.addingTimeInterval(99)) - 43.8) < 0.001)
        resume.play(since: start.addingTimeInterval(20))
        #expect(abs(resume.position(at: start.addingTimeInterval(25)) - 48.8) < 0.001)
    }

    // Sound that starts long after the voice ended is something else, like a video in a chat.
    @Test func aResumeThatNeverCameIsGivenUpSoonButAPauseIsWaitedOut() {
        var resume = SilentResume(song: jojo, artwork: nil, rate: 1, pausedAt: 33.8)
        #expect(resume.patience < 10)
        resume.play(since: start)
        resume.pause(at: start.addingTimeInterval(5))
        #expect(resume.patience > 300)
    }

    @Test func honorsTelegramsPlaybackSpeed() {
        var resume = SilentResume(song: jojo, artwork: nil, rate: 2, pausedAt: 10)
        resume.play(since: start)
        #expect(abs(resume.position(at: start.addingTimeInterval(5)) - 20) < 0.001)
    }

    @Test func reportsLikeTelegramWould() {
        var resume = SilentResume(song: jojo, artwork: "art", rate: 1, pausedAt: 33.8)
        resume.play(since: start)
        let state = resume.reported
        #expect(state.title == "Jojo")
        #expect(state.artist == "Winona Oak")
        #expect(Source(bundleID: state.bundleID) == .telegram)
        #expect(state.isPlaying)
        #expect(state.artworkBase64 == "art")
        #expect(abs(state.position(at: start.addingTimeInterval(2)) - 35.8) < 0.001)
    }

    @Test func takesTelegramsExactPositionOnlyWhilePaused() {
        // From a real recording: Lyps estimated 57.87s, Telegram then reported 58.69s.
        var resume = SilentResume(song: jojo, artwork: nil, rate: 1, pausedAt: 57.87)
        resume.correct(pausedAt: 58.69)
        #expect(resume.position(at: start) == 58.69)
        resume.play(since: start)
        resume.correct(pausedAt: 10)
        #expect(abs(resume.position(at: start.addingTimeInterval(1)) - 59.69) < 0.001)
    }

    @Test func endsPastTheSongsEnd() {
        var resume = SilentResume(song: jojo, artwork: nil, rate: 1, pausedAt: 200)
        resume.play(since: start)
        #expect(!resume.isFinished(at: start.addingTimeInterval(5)))
        #expect(resume.isFinished(at: start.addingTimeInterval(7)))
    }
}

@Suite struct ChoosingAPlayer {
    private func state(_ bundle: String, _ title: String, playing: Bool) -> PlaybackState {
        PlaybackState(["bundleIdentifier": bundle, "title": title, "playing": playing])
    }
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func theOneThatStartedLastIsShown() {
        var players = Players()
        let spotify = state("com.spotify.client", "S", playing: true), telegram = state("com.tdesktop.Telegram", "T", playing: true)
        #expect(players.choose(from: [.spotify: spotify], now: t0)?.source == .spotify)
        #expect(players.choose(from: [.spotify: spotify, .telegram: telegram], now: t0 + 1)?.source == .telegram)
        // Still so on the next report, and back to Spotify once Telegram pauses.
        #expect(players.choose(from: [.spotify: spotify, .telegram: telegram], now: t0 + 2)?.source == .telegram)
        let paused = state("com.tdesktop.Telegram", "T", playing: false)
        #expect(players.choose(from: [.spotify: spotify, .telegram: paused], now: t0 + 3)?.source == .spotify)
    }

    // From a real session: Telegram paused, and macOS kept naming it while Spotify played on.
    @Test func aPausedPlayerNeverHidesOneThatPlays() {
        var players = Players()
        let telegram = state("com.tdesktop.Telegram", "T", playing: false), spotify = state("com.spotify.client", "S", playing: true)
        #expect(players.choose(from: [.telegram: telegram, .spotify: spotify], now: t0)?.state.title == "S")
    }

    @Test func withBothPausedTheOneShownStays() {
        var players = Players()
        _ = players.choose(from: [.telegram: state("com.tdesktop.Telegram", "T", playing: true)], now: t0)
        let paused: [Source: PlaybackState] = [.telegram: state("com.tdesktop.Telegram", "T", playing: false), .spotify: state("com.spotify.client", "S", playing: false)]
        #expect(players.choose(from: paused, now: t0 + 1)?.source == .telegram)
        #expect(players.choose(from: [:], now: t0 + 2) == nil)
        // A song that was paused before Lyps opened isn't news.
        var fresh = Players()
        #expect(fresh.choose(from: paused, now: t0) == nil)
    }

    // Playing a video in the browser used to make Lyps drop the song that was still playing.
    @Test func otherAppsAreIgnoredAndOfTwoCopiesThePlayingOneCounts() {
        var players = Players()
        players.update([state("com.apple.Safari", "Video", playing: true), state("ru.keepcoder.Telegram", "Playing", playing: true),
                        state("com.tdesktop.Telegram", "Idle", playing: false)])
        #expect(players.states.count == 1)
        #expect(players[.telegram]?.title == "Playing")
    }
}
