import Foundation

/// One result the user can pick for a song.
struct LyricsMatch: Identifiable {
    let id = UUID()
    let title: String
    let artist: String
    var duration: TimeInterval?
    let lyrics: Lyrics

    /// Best fit first, without the copies LRCLIB has of popular songs. Synced lyrics come before
    /// plain ones, and LRCLIB before the others, whose lyrics can't be kept.
    static func ranked(_ matches: [LyricsMatch], for song: Track) -> [LyricsMatch] {
        func rank(_ match: LyricsMatch) -> Double {
            (Matching.rank(title: match.title, artist: match.artist, duration: match.duration, for: song) ?? 50)
                + (match.lyrics.synced.isEmpty ? 100 : 0) + (match.lyrics.source == nil ? 0 : 30)
        }
        var seen: Set<[String]> = []
        return matches.map { ($0, rank($0)) }.sorted { $0.1 < $1.1 }.map(\.0).filter { match in
            let length = match.duration.map { String(Int($0.rounded())) } ?? ""
            return seen.insert([Matching.normalized(match.title), Matching.normalized(match.artist), length, match.preview,
                                match.lyrics.synced.isEmpty ? "plain" : "synced", match.lyrics.source ?? ""]).inserted
        }
    }

    /// The first words, to tell results with the same name apart.
    var preview: String {
        let lines = lyrics.synced.isEmpty ? lyrics.plain : lyrics.synced.map(\.text)
        return lines.first { $0.split(separator: " ").count > 2 } ?? lines.first { !$0.isEmpty } ?? ""
    }
}

/// Lyrics from outside LRCLIB, for songs it doesn't have. Searched only when the user asks, or has
/// turned it on in Settings. What's found is shown and forgotten: never cached, never published.
struct OtherSources {
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    /// Throws only when nothing was found and a source failed, so one being down doesn't hide the other's results.
    func search(title: String, artist: String) async throws -> [LyricsMatch] {
        async let netEase = Result.of { try await netEase(title: title, artist: artist) }
        async let ovh = Result.of { try await lyricsOvh(title: title, artist: artist) }
        let results = await [netEase, ovh]
        let found = results.flatMap { (try? $0.get()) ?? [] }
        if found.isEmpty { for result in results { _ = try result.get() } }
        return found
    }

    /// The best match for a song, held to the same rules as LRCLIB's results.
    func best(for track: Track) async throws -> Lyrics? {
        let name = TitleCleaner.readings(title: track.title, artist: track.artist)[0]
        let wanted = Track(title: name.title, artist: name.artist, duration: track.duration)
        return try await search(title: name.title, artist: name.artist)
            .compactMap { match in
                Matching.rank(title: match.title, artist: match.artist, duration: match.duration, for: wanted)
                    .map { (match.lyrics, $0 + (match.lyrics.synced.isEmpty ? 100 : 0)) }
            }
            .min { $0.1 < $1.1 }?.0
    }

    // MARK: NetEase Cloud Music: synced lyrics

    private struct SongSearch: Decodable {
        struct Results: Decodable { let songs: [Song]? }
        struct Song: Decodable {
            struct Artist: Decodable { let name: String }
            let id: Int
            let name: String
            let artists: [Artist]
            let duration: Double
        }
        let result: Results?
    }

    private struct SongLyrics: Decodable {
        struct Text: Decodable { let lyric: String? }
        let lrc: Text?
    }

    /// This address speaks HTTP/2, so all the requests share one connection. Far from China, opening
    /// one can take seconds, and some networks block it altogether.
    private static let netEase = "https://interface.music.163.com/api"

    private func netEase(title: String, artist: String) async throws -> [LyricsMatch] {
        let found: SongSearch? = try await get("\(Self.netEase)/search/get", [
            "type": "1", "limit": "5", "s": "\(artist) \(title)".trimmingCharacters(in: .whitespaces),
        ])
        return await withTaskGroup(of: (Int, LyricsMatch?).self) { group in
            for (index, song) in (found?.result?.songs ?? []).enumerated() {
                group.addTask {
                    // One that fails is left out, rather than taking the others with it.
                    let text: SongLyrics? = try? await get("\(Self.netEase)/song/lyric", ["id": String(song.id), "lv": "1"])
                    let lyrics = Self.lyrics(netEase: text?.lrc?.lyric ?? "")
                    return (index, lyrics.isEmpty ? nil : LyricsMatch(
                        title: song.name, artist: song.artists.map(\.name).joined(separator: ", "),
                        duration: song.duration / 1000, lyrics: lyrics))
                }
            }
            return await group.reduce(into: [(Int, LyricsMatch?)]()) { $0.append($1) }
                .sorted { $0.0 < $1.0 }.compactMap(\.1)
        }
    }

    /// Drops the credits NetEase puts in the first lines, like "作词 : Name" for the lyricist, and
    /// its note that a track is instrumental.
    static func lyrics(netEase text: String) -> Lyrics {
        let credit = /^\s*[\p{Han}\/\s]{1,12}\s*[:：]/
        let lines = text.contains("纯音乐") ? [] : LRC.parse(text).filter { !$0.text.contains(credit) }
        guard lines.contains(where: { !$0.text.isEmpty }) else { return Lyrics() }
        return Lyrics(synced: lines, plain: lines.map(\.text).filter { !$0.isEmpty }, source: "NetEase")
    }

    // MARK: lyrics.ovh: plain lyrics

    private struct Ovh: Decodable { let lyrics: String }

    private func lyricsOvh(title: String, artist: String) async throws -> [LyricsMatch] {
        guard !artist.isEmpty, !title.isEmpty else { return [] }
        let path = [artist, title].map { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
        let found: Ovh? = try await get("https://api.lyrics.ovh/v1/\(path[0])/\(path[1])", [:])
        // It can open with a French heading that names the song.
        let lines = Lyrics.plainLines(found?.lyrics).filter { !$0.hasPrefix("Paroles de la chanson") }
        return lines.isEmpty ? [] : [LyricsMatch(title: title, artist: artist, lyrics: Lyrics(plain: lines, source: "lyrics.ovh"))]
    }

    private func get<T: Decodable>(_ address: String, _ query: [String: String]) async throws -> T? {
        var url = URL(string: address)!
        if !query.isEmpty { url.append(queryItems: query.map(URLQueryItem.init)) }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Lyps/\(Updates.currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard status == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
