import Foundation
import Testing
@testable import Lyps

@Suite struct AskingForPermission {
    @Test func onlyMutingSpotifyNeedsItAndOncePerVersion() {
        // Each new version is a new app to macOS, which forgets the permission and would ask mid-ad.
        #expect(AdMuteMode.needsPrompt(mode: .app, askedFor: nil, version: "0.3.0"))
        #expect(AdMuteMode.needsPrompt(mode: .app, askedFor: "0.2.1", version: "0.3.0"))
        #expect(!AdMuteMode.needsPrompt(mode: .app, askedFor: "0.3.0", version: "0.3.0"))
        #expect(!AdMuteMode.needsPrompt(mode: .system, askedFor: nil, version: "0.3.0"))
        #expect(!AdMuteMode.needsPrompt(mode: .off, askedFor: nil, version: "0.3.0"))
    }
}

@Suite struct Announcements {
    // Keys and values as Spotify 1.3 sends them.
    @Test func theTrackIDSaysWhetherItIsAnAd() throws {
        let ad = try #require(SpotifyAnnouncement(["Track ID": "spotify:ad:000000012c603a6600000020316a17a1", "Name": "Carvana", "Player State": "Playing"]))
        #expect(ad.isAd && ad.isPlaying)
        let song = try #require(SpotifyAnnouncement(["Track ID": "spotify:track:4Pq0kZ3uOEcJmEFmXxqZXL", "Name": "Bluebird", "Player State": "Paused"]))
        #expect(!song.isAd && !song.isPlaying && song.title == "Bluebird")
        // Neither a podcast nor the user's own file is an ad, however few details they have.
        #expect(SpotifyAnnouncement(["Track ID": "spotify:episode:5x", "Player State": "Playing"])?.isAd == false)
        #expect(SpotifyAnnouncement(["Track ID": "spotify:local:::track01:30", "Player State": "Playing"])?.isAd == false)
    }

    @Test func stoppingComesWithoutATrack() {
        #expect(SpotifyAnnouncement(["Player State": "Stopped"]) == nil)
        #expect(SpotifyAnnouncement(nil) == nil)
    }
}

@Suite struct FollowingSpotifyAds {
    private func says(_ kind: String, _ title: String, _ state: String = "Playing") -> SpotifyAnnouncement? {
        SpotifyAnnouncement(["Track ID": "spotify:\(kind):x", "Name": title, "Player State": state])
    }
    private func song(_ title: String, playing: Bool = true) -> PlaybackState {
        PlaybackState(["title": title, "album": "Album", "trackNumber": 3, "durationMicros": 200_000_000.0, "playing": playing])
    }
    private func ad(_ title: String, playing: Bool = true) -> PlaybackState {
        PlaybackState(["title": title, "album": "", "trackNumber": 0, "durationMicros": 30_000_000.0, "playing": playing])
    }

    @Test func anAdCountsAtOnceWhileMacOSStillReportsTheSong() {
        var ads = SpotifyAds()
        ads.report(song("One"))
        ads.announce(says("ad", "Carvana"))
        #expect(ads.adPlaying)
        ads.report(song("One")) // the last word on the song, arriving late
        #expect(ads.adPlaying)
        ads.report(ad("Carvana"))
        #expect(ads.adPlaying)
        ads.announce(says("track", "Two"))
        #expect(!ads.adPlaying)
        ads.report(ad("Carvana")) // and the same after the ad
        #expect(!ads.adPlaying)
    }

    // What the old guess got wrong: an ad that looks like a song, and a song that looks like an ad.
    @Test func theAnnouncementOverrulesHowItLooks() {
        var ads = SpotifyAds()
        ads.announce(says("ad", "Sponsored single"))
        ads.report(song("Sponsored single"))
        #expect(ads.adPlaying)
        ads.announce(says("local", "Voice memo"))
        ads.report(ad("Voice memo"))
        #expect(!ads.adPlaying)
    }

    @Test func aPausedAdNeedsNoMute() {
        var ads = SpotifyAds()
        ads.announce(says("ad", "Carvana"))
        ads.announce(says("ad", "Carvana", "Paused"))
        #expect(!ads.adPlaying)
        ads.announce(says("ad", "Carvana"))
        #expect(ads.adPlaying)
    }

    @Test func spotifyStoppingOrQuittingEndsTheAd() {
        var ads = SpotifyAds()
        ads.announce(says("ad", "Carvana"))
        ads.announce(nil)
        #expect(!ads.adPlaying)
    }

    @Test func anAdAlreadyPlayingWhenLypsOpensIsCaught() {
        var ads = SpotifyAds()
        ads.report(ad("Carvana"))
        #expect(ads.adPlaying)
        ads.announce(says("track", "Two"))
        #expect(!ads.adPlaying)
    }

    @Test func aMissedAnnouncementIsMadeUpForByMacOS() {
        var ads = SpotifyAds()
        ads.announce(says("track", "One"))
        ads.report(song("One"))
        ads.report(ad("Carvana"))
        #expect(ads.adPlaying)
        ads.report(song("Two"))
        #expect(!ads.adPlaying)
    }

    @Test func aGapInWhatMacOSReportsDoesNotEndTheAd() {
        var ads = SpotifyAds()
        ads.announce(says("ad", "Carvana"))
        ads.report(ad("Carvana"))
        ads.report(nil)
        ads.report(PlaybackState(["playing": true]))
        #expect(ads.adPlaying)
    }

    @Test func spotifysPlaceholderIsCaughtInAnyLanguage() {
        // It has no track number at all, and only English says "Advertisement".
        for title in ["Spotify – Advertisement", "Spotify – Werbung", "Spotify – Anuncio"] {
            #expect(SpotifyAds.looksLikeAd(PlaybackState(["title": title, "album": "", "durationMicros": 30_060_000.0])))
        }
        #expect(!SpotifyAds.looksLikeAd(PlaybackState(["title": "Interlude", "album": "Some Album", "durationMicros": 40_000_000.0])))
        // An untagged file of the user's own is longer than any ad.
        #expect(!SpotifyAds.looksLikeAd(PlaybackState(["title": "track01", "album": "", "durationMicros": 215_000_000.0])))
        #expect(!SpotifyAds.looksLikeAd(PlaybackState(["title": "track01", "album": "", "durationMicros": 0.0])))
    }
}

@Suite struct Muting {
    @Test func systemMuteRemembersEveryDeviceItMuted() {
        // Older versions stored one device; muting follows output changes, so now it's a list.
        #expect(SystemMute.uids(from: "BuiltInSpeakerDevice") == ["BuiltInSpeakerDevice"])
        #expect(SystemMute.uids(from: ["BuiltInSpeakerDevice", "AirPods"]) == ["BuiltInSpeakerDevice", "AirPods"])
        #expect(SystemMute.uids(from: nil).isEmpty)
    }

    @MainActor @Test func mutesAtOnceAndUnmutesOnlyAfterTheAdReallyEnds() async throws {
        var log: [String] = []
        let muter = AdMuter(settle: 0.2, mute: { log.append("mute") }, unmute: { log.append("unmute") })
        muter.update(adPlaying: true)
        muter.update(adPlaying: true)
        #expect(log == ["mute"])
        // The recorded glitch: the next song appears for a moment mid-ad.
        muter.update(adPlaying: false)
        #expect(muter.isMuted)
        try await Task.sleep(for: .milliseconds(50))
        muter.update(adPlaying: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(log == ["mute"])
        muter.update(adPlaying: false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(log == ["mute", "unmute"])
        #expect(!muter.isMuted)
    }

    @MainActor @Test func releaseUnmutesImmediately() {
        var log: [String] = []
        let muter = AdMuter(mute: { log.append("mute") }, unmute: { log.append("unmute") })
        muter.release()
        #expect(log.isEmpty)
        muter.update(adPlaying: true)
        muter.release()
        #expect(log == ["mute", "unmute"])
    }
}

/// Replays a real Spotify Free session recorded on a Mac, with song names replaced: 9 ads (video,
/// audio-only and Spotify's own "Advertisement" labels), about 80 songs, a mid-ad glitch, back-to-back
/// ads, and Telegram taking over Now Playing in the middle of an ad.
@Suite struct RecordedSpotifySession {
    private struct Event {
        let time: Double
        let state: PlaybackState
        let isAd: Bool?
    }

    /// The recording holds only what changed since the line before; this puts each state back together.
    private func events() throws -> [Event] {
        let url = try #require(Bundle.module.url(forResource: "spotify-session", withExtension: "jsonl", subdirectory: "Fixtures"))
        var fields: [String: Any] = [:]
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map { line in
            let json = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            let changed = json["payload"] as? [String: Any] ?? [:]
            fields = json["full"] as? Bool == false ? fields.merging(changed) { $1 }.filter { !($0.value is NSNull) } : changed
            return Event(time: json["t"] as? Double ?? 0, state: PlaybackState(fields), isAd: json["ad"] as? Bool)
        }
    }

    @Test func everyAdLooksLikeOneAndNoSongDoes() throws {
        let labelled = try events().filter { $0.isAd != nil }
        for event in labelled {
            #expect(SpotifyAds.looksLikeAd(event.state) == event.isAd, "\(event.state.title) at \(event.time)s")
        }
        #expect(labelled.count { $0.isAd == true } == 14)
        #expect(labelled.count { $0.isAd == false } == 83)
    }

    @Test(arguments: [true, false])
    func everyAdIsMutedAndEverySongIsNot(withAnnouncements: Bool) throws {
        var ads = SpotifyAds()
        var lastTitle = ""
        for event in try events() where Source(bundleID: event.state.bundleID) == .spotify {
            if withAnnouncements, let isAd = event.isAd, event.state.title != lastTitle {
                lastTitle = event.state.title
                ads.announce(SpotifyAnnouncement(["Track ID": isAd ? "spotify:ad:x" : "spotify:track:x", "Name": lastTitle,
                                                  "Player State": event.state.isPlaying ? "Playing" : "Paused"]))
            }
            ads.report(event.state)
            guard let isAd = event.isAd else { continue }
            #expect(ads.isAd == isAd, "\(event.state.title) at \(event.time)s")
            #expect(ads.adPlaying == (isAd && event.state.isPlaying), "\(event.state.title) at \(event.time)s")
        }
    }
}
