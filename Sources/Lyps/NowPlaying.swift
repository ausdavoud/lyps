import AppKit
import CoreAudio
import os

/// The players Lyps follows. Anything else macOS reports is ignored.
enum Source: String, CaseIterable {
    case spotify, telegram

    var bundleIDs: [String] {
        switch self {
        case .spotify: ["com.spotify.client"]
        case .telegram: ["com.tdesktop.Telegram", "ru.keepcoder.Telegram"]
        }
    }

    init?(bundleID: String) {
        guard let source = Self.allCases.first(where: { $0.bundleIDs.contains(bundleID) }) else { return nil }
        self = source
    }
}

/// A Telegram song paused for a voice message. When the voice ends, Telegram resumes the song but
/// may tell Now Playing nothing (voice closed) or keep reporting the finished voice (voice played
/// out). Telegram's audio output is then the only sign the song is playing, so its position is
/// kept here from the pause point.
struct SilentResume {
    let song: Track
    let artwork: String?
    let rate: Double
    private(set) var position: TimeInterval
    /// When playback last started; nil while paused.
    private(set) var startedAt: Date?
    private(set) var hasResumed = false

    /// How long Telegram may stay silent before this is given up. It resumes a song right after the
    /// voice ends, so sound that first comes much later is something else, like a video. Once the
    /// song has resumed, a silence is the user pausing it.
    var patience: TimeInterval { hasResumed ? 600 : 8 }

    init(song: Track, artwork: String?, rate: Double, pausedAt: TimeInterval) {
        (self.song, self.artwork, self.rate, position) = (song, artwork, rate, pausedAt)
    }

    var isPlaying: Bool { startedAt != nil }

    func position(at now: Date) -> TimeInterval {
        position + (startedAt.map { now.timeIntervalSince($0) * rate } ?? 0)
    }

    mutating func play(since start: Date) {
        guard startedAt == nil else { return }
        startedAt = start
        hasResumed = true
    }

    /// After a voice plays out, Telegram may report the song's exact position; better than the estimate.
    mutating func correct(pausedAt exact: TimeInterval) {
        guard startedAt == nil else { return }
        position = exact
    }

    mutating func pause(at now: Date) {
        position = position(at: now)
        startedAt = nil
    }

    /// Past the end, Telegram has moved on to another track or stopped.
    func isFinished(at now: Date) -> Bool { song.duration > 0 && position(at: now) > song.duration + 2 }

    /// What Now Playing would have reported, so the rest of Lyps needs no special case.
    var reported: PlaybackState {
        var payload: [String: Any] = [
            "bundleIdentifier": "com.tdesktop.Telegram", "elapsedTimeMicros": position * 1_000_000,
            "playing": isPlaying, "playbackRate": isPlaying ? rate : 0,
        ]
        if let startedAt { payload["timestampEpochMicros"] = startedAt.timeIntervalSince1970 * 1_000_000 }
        return PlaybackState(payload).showing(song, artwork: artwork)
    }
}

enum TelegramAudio {
    static var isRunning: Bool {
        Source.telegram.bundleIDs.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    }

    /// Bundle IDs of processes macOS knows as audio clients, such as an app's helper processes.
    static func bundleIDs(withPrefix prefix: String) -> [String] {
        audioProcesses().compactMap { process in
            var query = address(kAudioProcessPropertyBundleID)
            var value: Unmanaged<CFString>?
            var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(process, &query, 0, nil, &size, &value) == noErr,
                  let id = value?.takeRetainedValue() as String?, id.hasPrefix(prefix) else { return nil }
            return id
        }
    }

    /// Whether macOS reports Telegram producing sound. Reading this needs no permission.
    static func isPlaying() -> Bool {
        #if DEBUG
        if let flag = ProcessInfo.processInfo.environment["LYPS_FAKE_TELEGRAM_AUDIO"] {
            return FileManager.default.fileExists(atPath: flag)
        }
        #endif
        let telegram = Source.telegram.bundleIDs.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }.map(\.processIdentifier)
        guard !telegram.isEmpty else { return false }
        return audioProcesses().contains { process in
            telegram.contains(property(process, kAudioProcessPropertyPID, pid_t(0)))
                && property(process, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func audioProcesses() -> [AudioObjectID] {
        var query = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &query, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &query, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func property<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ fallback: T) -> T {
        var query = address(selector)
        var value = fallback
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &query, 0, nil, &size, &value) == noErr ? value : fallback
    }
}

enum TelegramResume {
    /// Telegram can resume music after a voice message with the title wiped. It also publishes no
    /// title when an item is replayed or between tracks, voice messages included. Only a resume
    /// carries on from where the remembered song paused; anything else starts near zero, so a song
    /// paused in its first seconds can't be told apart and isn't continued.
    static func song(title: String, position: TimeInterval, remembered: Track?, pausedAt: TimeInterval) -> Track? {
        guard title.isEmpty, let remembered, pausedAt > 2.5, abs(position - pausedAt) <= 2.5 else { return nil }
        return remembered
    }

    /// Telegram pauses a song itself just before a voice message plays. One paused earlier was paused
    /// by the user, and won't come back when the voice ends.
    static func voiceInterrupted(songLastPlayed: Date?, now: Date = Date()) -> Bool {
        songLastPlayed.map { now.timeIntervalSince($0) < 3 } ?? false
    }
}

/// Every player's latest state, and which one's song to show. Each is followed on its own, because
/// macOS names a single app as now playing: whichever started last, browser tabs included.
struct Players {
    private(set) var states: [Source: PlaybackState] = [:]
    private var startedAt: [Source: Date] = [:]
    private var shown: Source?

    subscript(source: Source) -> PlaybackState? { states[source] }

    mutating func update(_ reported: [PlaybackState]) {
        states = [:]
        for state in reported {
            guard let source = Source(bundleID: state.bundleID) else { continue }
            // Two copies of an app can run at once; the one that's playing matters.
            if states[source]?.isPlaying != true { states[source] = state }
        }
    }

    /// Picks among the players that have a song: one that's playing beats one that's paused, and of
    /// two playing, the one that started last. With all paused, the one already shown stays.
    mutating func choose(from songs: [Source: PlaybackState], now: Date = Date()) -> (source: Source, state: PlaybackState)? {
        for source in Source.allCases {
            if songs[source]?.isPlaying != true { startedAt[source] = nil }
            else if startedAt[source] == nil { startedAt[source] = now }
        }
        let playing = startedAt.max { $0.value < $1.value }?.key
        shown = playing ?? shown.flatMap { songs[$0] == nil ? nil : $0 }
        return shown.flatMap { source in songs[source].map { (source, $0) } }
    }
}

/// What one player reported.
struct PlaybackState {
    private var fields: [String: Any]

    init(_ fields: [String: Any] = [:]) { self.fields = fields }

    /// The same playback, but of `song`: for when a player leaves out what it's playing.
    func showing(_ song: Track, artwork: String?) -> PlaybackState {
        var copy = self
        copy.fields["title"] = song.title
        copy.fields["artist"] = song.artist
        copy.fields["album"] = song.album
        copy.fields["durationMicros"] = song.duration * 1_000_000
        copy.fields["artworkData"] = artwork
        return copy
    }

    var track: Track { Track(title: title, artist: artist, album: album, duration: duration) }
    var title: String { fields["title"] as? String ?? "" }
    var artist: String { fields["artist"] as? String ?? "" }
    var album: String { fields["album"] as? String ?? "" }
    var isPlaying: Bool { fields["playing"] as? Bool ?? false }
    var artworkBase64: String? { fields["artworkData"] as? String }
    var trackNumber: Int? { (fields["trackNumber"] as? NSNumber)?.intValue }
    var duration: TimeInterval { (fields["durationMicros"] as? Double ?? 0) / 1_000_000 }
    var bundleID: String { fields["bundleIdentifier"] as? String ?? "" }

    var rate: Double {
        let reported = fields["playbackRate"] as? Double ?? 1
        return reported > 0 ? reported : 1
    }

    /// Players report position only when it changes unexpectedly, so it's projected forward from then.
    func position(at now: Date = Date()) -> TimeInterval {
        let elapsed = (fields["elapsedTimeMicros"] as? Double ?? 0) / 1_000_000
        guard isPlaying, let stamp = fields["timestampEpochMicros"] as? Double else { return elapsed }
        return elapsed + (now.timeIntervalSince1970 - stamp / 1_000_000) * rate
    }
}

/// Runs the bridge as a child process and delivers what it reports on the main thread.
final class NowPlayingBridge {
    var onPlayers: (([PlaybackState]) -> Void)?
    /// False once the bridge keeps dying, which most likely means a macOS update closed the loophole.
    var onHealthChange: ((Bool) -> Void)?

    private var process: Process?
    private var failures = 0
    private var wanted = false

    /// Loads the bridge library into perl, one of the system's own programs, which may read Now Playing.
    private static let loader = """
        use DynaLoader;
        my $bridge = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
        DynaLoader::dl_install_xsub("main::stream", DynaLoader::dl_find_symbol($bridge, "lyps_stream"));
        &stream();
        """

    private var command: (executable: String, arguments: [String])? {
        #if DEBUG
        if let fake = ProcessInfo.processInfo.environment["LYPS_BRIDGE"] { return ("/bin/sh", ["-c", fake]) }
        #endif
        guard let library = Bundle.main.privateFrameworksURL?.appendingPathComponent("PlayerBridge.dylib").path,
              FileManager.default.fileExists(atPath: library) else { return nil }
        return ("/usr/bin/perl", ["-e", Self.loader, library])
    }

    var isAvailable: Bool { command != nil }

    /// macOS moves a downloaded app to a read-only location if it's opened without being moved first.
    static var needsMovingToApplications: Bool { Bundle.main.bundlePath.contains("/AppTranslocation/") }

    func start() {
        wanted = true
        let bundle = Bundle.main.bundleURL
        if bundle.pathExtension == "app" { Self.clearQuarantine(in: bundle) }
        launch()
    }

    /// perl refuses to load the bridge from an app bundle still flagged as downloaded. Running at all
    /// means the user already approved this app in Privacy & Security, so the flag has done its job.
    static func clearQuarantine(in folder: URL) {
        let contents = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        for case let url as URL in contents?.allObjects ?? [] {
            removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        }
        removexattr(folder.path, "com.apple.quarantine", XATTR_NOFOLLOW)
    }

    func stop() {
        wanted = false
        process?.terminate()
        process = nil
    }

    private func launch() {
        guard wanted, process == nil else { return }
        guard let command else { onHealthChange?(false); return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.executable)
        process.arguments = command.arguments
        let players = Source.allCases.flatMap(\.bundleIDs).joined(separator: ",")
        process.environment = ProcessInfo.processInfo.environment.merging(["LYPS_PLAYERS": players]) { $1 }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        var buffer = Data()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { handle.readabilityHandler = nil; return }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
                buffer = Data(buffer[buffer.index(after: newline)...])
                guard let players = message?["players"] as? [[String: Any]] else { continue }
                DispatchQueue.main.async {
                    guard let self else { return }
                    if self.failures > 0 { self.failures = 0; self.onHealthChange?(true) }
                    self.onPlayers?(players.map(PlaybackState.init))
                }
            }
        }

        process.terminationHandler = { [weak self] finished in
            Logger(subsystem: "app.lyps.Lyps", category: "bridge").error("bridge exited with status \(finished.terminationStatus, privacy: .public)")
            DispatchQueue.main.async {
                guard let self, self.process === finished else { return }
                self.process = nil
                guard self.wanted else { return }
                self.failures += 1
                if self.failures >= 3 { self.onHealthChange?(false) }
                let delay = min(pow(2, Double(self.failures)), 60)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.launch() }
            }
        }

        do {
            try process.run()
            Logger(subsystem: "app.lyps.Lyps", category: "bridge").info("bridge started")
            self.process = process
        } catch {
            onHealthChange?(false)
        }
    }
}
