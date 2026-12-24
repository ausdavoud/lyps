import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Foundation only, so this file can carry over to Linux/Windows.

struct LyricLine: Codable, Equatable {
    let time: TimeInterval
    let text: String
}

/// A song's lyrics: timed lines to follow the song, and the plain text, which LRCLIB sometimes
/// has on its own.
struct Lyrics: Codable, Equatable {
    var synced: [LyricLine] = []
    var plain: [String] = []
    /// Where the words came from, when that's neither LRCLIB nor the user. Those belong to their
    /// publishers: they may be shown here, but never published, even after the user edits them.
    var source: String? = nil

    var isEmpty: Bool { synced.isEmpty && plain.isEmpty }

    /// One entry per sung line; blank lines only separate verses.
    static func plainLines(_ text: String?) -> [String] {
        (text ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// Lyrics as editable text: one line per lyric, each with its time in LRC form when synced.
enum LyricsText {
    private static let leadingStamp = /^\s*\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]\s*/

    static func stamp(_ time: TimeInterval) -> String {
        let hundredths = Int((max(time, 0) * 100).rounded())
        return String(format: "[%02d:%02d.%02d]", hundredths / 6000, hundredths / 100 % 60, hundredths % 100)
    }

    static func lrc(_ lines: [LyricLine]) -> String {
        lines.map { $0.text.isEmpty ? stamp($0.time) : "\(stamp($0.time)) \($0.text)" }.joined(separator: "\n")
    }

    static func editable(_ lyrics: Lyrics) -> String {
        lyrics.synced.isEmpty ? lyrics.plain.joined(separator: "\n") : lrc(lyrics.synced)
    }

    /// Reads edited text. With no times at all, the lyrics are plain, ready to time by tapping.
    /// Otherwise a line without a time, like one just broken off another, gets an estimate spread
    /// evenly between its timed neighbors; `estimated` says how many, so the user can check them.
    static func parse(_ text: String) -> (lyrics: Lyrics, estimated: Int) {
        var entries: [(time: TimeInterval?, text: String)] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if let match = line.firstMatch(of: leadingStamp) {
                let fraction = match.3.map { Double("0.\($0)") ?? 0 } ?? 0
                let time = Double(match.1)! * 60 + Double(match.2)! + fraction
                entries.append((time, line[match.range.upperBound...].trimmingCharacters(in: .whitespaces)))
            } else {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { entries.append((nil, trimmed)) }
            }
        }
        let plain = entries.map(\.text).filter { !$0.isEmpty }
        let timed = entries.indices.filter { entries[$0].time != nil }
        guard let first = timed.first, let last = timed.last else { return (Lyrics(plain: plain), 0) }

        var times = entries.map(\.time)
        let start = times[first]!
        for i in 0..<first { times[i] = start * Double(i) / Double(first) }
        for (a, b) in zip(timed, timed.dropFirst()) where b - a > 1 {
            let (ta, tb) = (times[a]!, times[b]!)
            for i in (a + 1)..<b { times[i] = ta + (tb - ta) * Double(i - a) / Double(b - a) }
        }
        for i in (last + 1)..<entries.count { times[i] = times[last]! + 3 * Double(i - last) }

        let synced = zip(times, entries).map { LyricLine(time: $0!, text: $1.text) }
        return (Lyrics(synced: synced.sorted { $0.time < $1.time }, plain: plain), entries.count - timed.count)
    }
}

/// Times plain lyrics by hand: the user taps as each line starts.
struct TimingSession {
    let track: Track
    let lines: [String]
    var source: String? = nil
    private(set) var times: [TimeInterval] = []

    /// The line the next tap times.
    var next: Int { times.count }
    var isComplete: Bool { times.count == lines.count }

    /// False when the tap was ignored: every line is timed already, or the position isn't past the
    /// previous tap, because the song is paused or was rewound.
    @discardableResult
    mutating func tap(at position: TimeInterval) -> Bool {
        guard !isComplete, position > (times.last ?? -1) else { return false }
        times.append(max(position, 0))
        return true
    }

    mutating func undo() {
        if !times.isEmpty { times.removeLast() }
    }

    var result: [LyricLine] { zip(times, lines).map { LyricLine(time: $0, text: $1) } }
}

struct Track: Equatable, Hashable {
    var title: String
    var artist: String
    var album: String = ""
    var duration: TimeInterval = 0
}

// MARK: - LRC

enum LRC {
    private static let stamp = /\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]/

    /// One line can carry several timestamps when a chorus repeats.
    static func parse(_ source: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        for raw in source.split(whereSeparator: \.isNewline) {
            let stamps = raw.matches(of: stamp)
            guard let last = stamps.last else { continue }
            let text = raw[last.range.upperBound...].trimmingCharacters(in: .whitespaces)
            for match in stamps {
                let fraction = match.3.map { Double("0.\($0)") ?? 0 } ?? 0
                let time = Double(match.1)! * 60 + Double(match.2)! + fraction
                lines.append(LyricLine(time: time, text: text))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    /// Index of the line being sung at `time`, or nil before the first line.
    static func index(in lines: [LyricLine], at time: TimeInterval) -> Int? {
        var low = 0, high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if lines[mid].time <= time { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : low - 1
    }
}

// MARK: - Timing nudge

/// How far to shift a song's lyrics, for ones that run early or late. Positive means later.
enum TimingNudge {
    static let step: TimeInterval = 0.25
    private static let limit: TimeInterval = 30

    static func adjusted(_ offset: TimeInterval, by change: TimeInterval) -> TimeInterval {
        min(max(offset + change, -limit), limit)
    }

    /// The song, not the file: the same title and artist share a nudge across apps.
    static func key(for track: Track) -> String {
        "\(track.title)|\(track.artist)".lowercased()
    }

    static func label(_ offset: TimeInterval) -> String {
        if offset == 0 { return "Lyrics timing reset" }
        let amount = String(format: "%.2fs", abs(offset))
        return offset > 0 ? "Lyrics \(amount) later" : "Lyrics \(amount) earlier"
    }
}

// MARK: - Cleaning messy titles

enum TitleCleaner {
    private static let audioExtension = /(?i)\.(mp3|m4a|flac|ogg|opus|wav|aac|wma)$/
    private static let noiseBrackets = /(?i)\s*[\(\[][^\)\]]*(official|video|lyric|audio|visuali[sz]er|\bhd\b|\b4k\b|\bmv\b|feat\.?|ft\.?|\b(128|192|256|320)\b)[^\)\]]*[\)\]]/
    /// Telegram channels sign the files they post, in the title or the artist.
    private static let signature = /(?i)(https?:\/\/\S+|\bwww\.\S+|\bt\.me\/\S+|(^|\s)@\w{3,}|\b[\w-]+\.(com|ir|net|org)\b)/
    private static let trackNumber = /^\d{2}\s*[.\-–]\s+/
    private static let separators = [" - ", " – ", " — ", " • ", " | "]

    static func isAudioFile(_ title: String) -> Bool { title.contains(audioExtension) }

    /// What the song might be called, likeliest first. Spotify adds "Song - Remastered 2011". Telegram
    /// files often have "Artist - Song (Official Audio)", or the reverse, or a file name as their title.
    static func readings(title: String, artist: String) -> [(title: String, artist: String)] {
        var name = title.replacing(audioExtension, with: "")
        if name != title { name = name.replacingOccurrences(of: "_", with: " ") }
        name = strip(name.replacing(noiseBrackets, with: "").replacing(trackNumber, with: ""))
        let artist = strip(artist)

        for separator in separators {
            let parts = name.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { continue }
            let split = [(title: parts[1], artist: parts[0]), (title: parts[0], artist: parts[1])]
            if artist.isEmpty { return split }
            if Matching.overlaps(parts[0], artist) { return [(parts[1], artist)] }
            if Matching.overlaps(parts[1], artist) { return [(parts[0], artist)] }
            return [(parts[0], artist)] + split
        }
        return [(name, artist)]
    }

    /// An empty result means the signature was all there was, so the original stays.
    private static func strip(_ text: String) -> String {
        let stripped = text.replacing(signature, with: "").trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "-–—|•")))
        return stripped.isEmpty ? text.trimmingCharacters(in: .whitespaces) : stripped
    }
}

// MARK: - Privacy

enum Privacy {
    /// A clock time on its own, not part of a longer number like a date or a version.
    private static let clockTime = /(^|[^\p{Nd}:.٫])\p{Nd}{1,2}([:.٫]|\s?h\s?)\p{Nd}{2}($|[^\p{Nd}:.٫])/
    private static let labels: Set = ["voice message", "video message", "audio", "unknown track"]

    /// Telegram reports voice messages to Now Playing too, with nothing marking them, and their
    /// sender's name must never be looked up. Telegram Desktop titles one with its date and time and
    /// names the sender as the artist: "today at 14:02" by "Sara", with the words translated. A song
    /// can lack an artist, but a dated voice message never does. Telegram for macOS does it the
    /// other way around: "Sara" by "Voice Message".
    /// A song with a time inside its title, like "11:11 (Acoustic)", loses lyrics; that's the right way to fail.
    static func isVoiceMessage(title: String, artist: String) -> Bool {
        if labels.contains(artist.lowercased()) { return true }
        if artist.isEmpty { return labels.contains(title.lowercased()) }
        let onlyATime = !title.contains(where: \.isLetter)
        return title.contains(clockTime) && !onlyATime && !TitleCleaner.isAudioFile(title)
    }
}

// MARK: - Text direction

/// True when the first letter is from a right-to-left script.
func isRightToLeft(_ text: String) -> Bool {
    for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
        default: return false
        }
    }
    return false
}

// MARK: - LRCLIB

struct LRCLIBRecord: Decodable {
    let trackName: String
    let artistName: String
    let duration: Double?
    let instrumental: Bool?
    let syncedLyrics: String?
    var plainLyrics: String? = nil
}

enum Matching {
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    /// "Song (Live)" and "Song - Remastered 2011" are both "Song"; the length tells versions apart.
    private static func base(_ title: String) -> String {
        let bare = normalized(title.replacing(/\s*[\(\[][^\)\]]*[\)\]]/, with: "").replacing(/\s+[-–]\s.*$/, with: ""))
        return bare.isEmpty ? normalized(title) : bare
    }

    static func overlaps(_ a: String, _ b: String) -> Bool {
        let (a, b) = (normalized(a), normalized(b))
        return !a.isEmpty && !b.isEmpty && (a.contains(b) || b.contains(a))
    }

    /// How well a result fits the song; lower is better, nil is a different song. Wrong lyrics are
    /// worse than none, so the title has to match along with the artist, or, when the artist is
    /// missing, wrong or in another script, with nearly the exact length.
    static func rank(title: String, artist: String, duration: TimeInterval?, for track: Track) -> Double? {
        let gap = duration.flatMap { track.duration > 0 && $0 > 0 ? abs($0 - track.duration) : nil }
        let sameTitle = base(title) == base(track.title)
        if overlaps(artist, track.artist) {
            guard sameTitle || (gap != nil && overlaps(title, track.title)) else { return nil }
            guard gap ?? 0 <= 5 else { return nil }
            return (sameTitle ? 0 : 10) + (gap ?? 0)
        }
        guard sameTitle, let gap, gap <= 2 else { return nil }
        return 20 + gap
    }

    /// The best result with lyrics, under any reading of the song's name. With `synced` false, it
    /// looks for plain lyrics instead.
    static func best(_ records: [LRCLIBRecord], track: Track, synced: Bool = true) -> LRCLIBRecord? {
        let readings = TitleCleaner.readings(title: track.title, artist: track.artist)
        let ranked = records.compactMap { record -> (record: LRCLIBRecord, rank: Double)? in
            let text = synced ? record.syncedLyrics : record.plainLyrics
            guard record.instrumental != true, text?.isEmpty == false else { return nil }
            let ranks = readings.compactMap {
                rank(title: record.trackName, artist: record.artistName, duration: record.duration,
                     for: Track(title: $0.title, artist: $0.artist, duration: track.duration))
            }
            return ranks.min().map { (record, $0) }
        }
        return ranked.min { $0.rank < $1.rank }?.record
    }
}

struct LRCLIB {
    enum Failure: Error { case badStatus(Int) }

    private static let base = "https://lrclib.net/api"
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    /// Synced lyrics when any version has them, otherwise plain lyrics, otherwise nothing. Throws if
    /// a request failed and the others found nothing, so a bad connection never counts as "no lyrics".
    func lyrics(for track: Track) async throws -> Lyrics {
        let readings = TitleCleaner.readings(title: track.title, artist: track.artist)
        let name = readings[0]
        async let exact = Result.of { try await exactRecord(track) }
        async let fielded = Result.of {
            name.artist.isEmpty ? [] : try await search(["track_name": name.title, "artist_name": name.artist])
        }
        async let anywhere = Result.of { try await search(["q": "\(name.artist) \(name.title)".trimmingCharacters(in: .whitespaces)]) }

        let first = await [exact, fielded, anywhere]
        // The exact entry is LRCLIB's own match, so it needs no ranking.
        if let record = try? first[0].get().first, let synced = record.syncedLyrics, !synced.isEmpty {
            return Lyrics(synced: LRC.parse(synced), plain: Lyrics.plainLines(record.plainLyrics))
        }
        var results = first
        var records = first.flatMap { (try? $0.get()) ?? [] }
        if Matching.best(records, track: track) == nil, !name.artist.isEmpty {
            // The artist may be tagged wrong, or be in another script on LRCLIB.
            let title = readings.count > 1 ? "\(readings[1].artist) \(readings[1].title)" : name.title
            results.append(await Result.of { try await search(["q": title]) })
            records += (try? results.last?.get()) ?? []
        }
        if let best = Matching.best(records, track: track) {
            return Lyrics(synced: LRC.parse(best.syncedLyrics ?? ""), plain: Lyrics.plainLines(best.plainLyrics))
        }
        let plain = (try? first[0].get().first?.plainLyrics) ?? Matching.best(records, track: track, synced: false)?.plainLyrics
        let lyrics = Lyrics(plain: Lyrics.plainLines(plain))
        if lyrics.isEmpty { for result in results { _ = try result.get() } }
        return lyrics
    }

    /// Everything with lyrics that a search finds, for the user to pick from.
    func matches(title: String, artist: String) async throws -> [LyricsMatch] {
        try await search(["q": "\(artist) \(title)".trimmingCharacters(in: .whitespaces)]).compactMap { record in
            let lyrics = Lyrics(synced: LRC.parse(record.syncedLyrics ?? ""), plain: Lyrics.plainLines(record.plainLyrics))
            return lyrics.isEmpty ? nil : LyricsMatch(title: record.trackName, artist: record.artistName, duration: record.duration, lyrics: lyrics)
        }
    }

    private func search(_ query: [String: String]) async throws -> [LRCLIBRecord] {
        try await get("search", query) ?? []
    }

    private func exactRecord(_ track: Track) async throws -> [LRCLIBRecord] {
        guard !track.artist.isEmpty, !track.album.isEmpty, track.duration > 0 else { return [] }
        let record: LRCLIBRecord? = try await get("get", [
            "track_name": track.title, "artist_name": track.artist,
            "album_name": track.album, "duration": String(Int(track.duration.rounded())),
        ])
        return record.map { $0.instrumental == true ? [] : [$0] } ?? []
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String]) async throws -> T? {
        var components = URLComponents(string: "\(Self.base)/\(path)")!
        components.queryItems = query.map(URLQueryItem.init)
        // URLComponents leaves "+" alone, which servers read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: components.url!, timeoutInterval: 10)
        request.setValue("Lyps/\(Updates.currentVersion) (https://github.com/ausdavoud/lyps)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard status == 200 else { throw Failure.badStatus(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

extension Result where Failure == Error {
    static func of(_ body: () async throws -> Success) async -> Result {
        do { return .success(try await body()) } catch { return .failure(error) }
    }
}

// MARK: - Disk cache

struct LyricsCache {
    let directory: URL

    /// The number goes up when matching gets stricter, so songs matched wrongly before are looked up again.
    static let standard = LyricsCache(directory: FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Lyps/2", isDirectory: true))

    /// Lyrics the user timed by hand. Kept out of Caches, which macOS may clear, losing the work.
    static let timedByUser = LyricsCache(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Lyps/Timed", isDirectory: true))

    private func file(for track: Track) -> URL {
        // FNV-1a: String.hashValue changes every launch, so it can't name a file.
        // shortcut: a 64-bit collision would show another song's lyrics, too rare to matter here.
        let key = "\(track.title)|\(track.artist)|\(Int(track.duration.rounded()))".lowercased()
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return directory.appendingPathComponent("\(String(hash, radix: 16)).json")
    }

    func load(_ track: Track) -> Lyrics? {
        guard let data = try? Data(contentsOf: file(for: track)) else { return nil }
        if let lyrics = try? JSONDecoder().decode(Lyrics.self, from: data) { return lyrics }
        // Earlier versions stored only the synced lines.
        return (try? JSONDecoder().decode([LyricLine].self, from: data)).map { Lyrics(synced: $0) }
    }

    func remove(_ track: Track) throws {
        let url = file(for: track)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    func save(_ lyrics: Lyrics, for track: Track) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(lyrics).write(to: file(for: track), options: .atomic)
    }
}
