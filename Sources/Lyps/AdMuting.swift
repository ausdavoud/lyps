import AppKit
import CoreAudio
import os

private let log = Logger(subsystem: "app.lyps.Lyps", category: "ads")

enum AdMuteMode: String, CaseIterable {
    case off, system, app

    /// Muting only Spotify needs macOS's audio permission. It's asked for when the user picks that
    /// mode, and once after each update: Lyps has no paid Apple signature, so macOS forgets the
    /// permission with every new version, and would otherwise ask in the middle of an ad.
    static func needsPrompt(mode: AdMuteMode, askedFor asked: String?, version: String) -> Bool {
        mode == .app && asked != version
    }
}

/// What Spotify itself tells any app that listens, each time its track or play state changes. The
/// track ID says outright whether it's an ad. Reading it needs no permission.
struct SpotifyAnnouncement {
    static let name = Notification.Name("com.spotify.client.PlaybackStateChanged")

    let title: String
    let isAd: Bool
    let isPlaying: Bool

    /// Nil when Spotify has stopped, which comes without a track.
    init?(_ info: [AnyHashable: Any]?) {
        guard let id = info?["Track ID"] as? String else { return nil }
        title = info?["Name"] as? String ?? ""
        isAd = id.hasPrefix("spotify:ad:")
        isPlaying = info?["Player State"] as? String == "Playing"
    }
}

/// Whether Spotify is in an ad. Its own announcement decides. What macOS reports, which arrives a
/// moment later, fills in only what no announcement covers: an ad already playing when Lyps opens.
struct SpotifyAds {
    private(set) var isAd = false
    private(set) var isPlaying = false
    private var announced: SpotifyAnnouncement?
    private var reportedTitle: String?
    /// What macOS was still reporting when the announcement came, so it isn't taken for news.
    private var staleTitle: String?

    var adPlaying: Bool { isAd && isPlaying }

    mutating func announce(_ announcement: SpotifyAnnouncement?) {
        announced = announcement
        staleTitle = reportedTitle
        isAd = announcement?.isAd ?? false
        isPlaying = announcement?.isPlaying ?? false
    }

    mutating func report(_ state: PlaybackState?) {
        guard let state else {
            // Not reported yet, or Spotify quit; `announce(nil)` ends the ad when it quits.
            reportedTitle = nil
            return
        }
        reportedTitle = state.title
        if state.title == staleTitle { return }
        staleTitle = nil
        isPlaying = state.isPlaying
        if state.title.isEmpty || state.title == announced?.title { return }
        isAd = Self.looksLikeAd(state)
    }

    /// Ads either carry Spotify's own "Advertisement" title or have no album and no track number,
    /// unlike any song. That also catches the placeholder in other languages. The length limit
    /// keeps an untagged local file, which can also lack an album, playing.
    static func looksLikeAd(_ state: PlaybackState) -> Bool {
        if state.album.isEmpty, state.title.localizedCaseInsensitiveContains("Advertisement") { return true }
        return state.album.isEmpty && (state.trackNumber ?? 0) == 0 && state.duration > 0 && state.duration <= 65
    }
}

/// Mutes as soon as an ad starts, and unmutes once something else has played for a moment:
/// mid-ad, Spotify briefly reported the next song for about a second before the ad went on.
@MainActor
final class AdMuter {
    private let mute: () -> Void
    private let unmute: () -> Void
    private let settle: TimeInterval
    private var muted = false
    private var pendingUnmute: DispatchWorkItem?

    var isMuted: Bool { muted }

    init(settle: TimeInterval = 1.5, mute: @escaping () -> Void, unmute: @escaping () -> Void) {
        (self.settle, self.mute, self.unmute) = (settle, mute, unmute)
    }

    func update(adPlaying: Bool) {
        if adPlaying {
            pendingUnmute?.cancel()
            pendingUnmute = nil
            guard !muted else { return }
            muted = true
            mute()
        } else if muted, pendingUnmute == nil {
            let work = DispatchWorkItem { [weak self] in self?.release() }
            pendingUnmute = work
            DispatchQueue.main.asyncAfter(deadline: .now() + settle, execute: work)
        }
    }

    /// Unmutes now, for quitting or turning the feature off.
    func release() {
        pendingUnmute?.cancel()
        pendingUnmute = nil
        guard muted else { return }
        muted = false
        unmute()
    }
}

// MARK: - Muting everything

/// Mutes the current output device. Remembers what it did, so sound comes back even if Lyps
/// quits unexpectedly mid-ad: the next launch restores it. Called again while an ad plays, so
/// switching outputs mid-ad (plugging in headphones, say) mutes the new one too.
enum SystemMute {
    private static let rememberedKey = "adMutedDeviceUID"
    nonisolated(unsafe) private static var unavailable: String?

    /// The devices Lyps muted. Older versions stored a single one.
    static func uids(from stored: Any?) -> [String] {
        stored as? [String] ?? (stored as? String).map { [$0] } ?? []
    }

    private static var remembered: [String] {
        get { uids(from: UserDefaults.standard.object(forKey: rememberedKey)) }
        set { newValue.isEmpty ? UserDefaults.standard.removeObject(forKey: rememberedKey) : UserDefaults.standard.set(newValue, forKey: rememberedKey) }
    }

    static var isActive: Bool { !remembered.isEmpty }

    static func mute() {
        guard let device = defaultOutput(), let uid = uid(of: device), !remembered.contains(uid) else { return }
        switch isMuted(device) {
        case true?: return // muted already, by the user; leave it to them
        case nil:
            if unavailable != uid { log.error("system mute unavailable for the current output") }
            unavailable = uid
            return
        case false?:
            guard setMuted(device, true) else { return }
            remembered.append(uid)
            log.notice("ad: muted system output")
        }
    }

    static func unmute() {
        let uids = remembered
        guard !uids.isEmpty else { return }
        remembered = []
        for uid in uids {
            if let device = device(uid: uid) { _ = setMuted(device, false) }
        }
        log.notice("ad: unmuted system output")
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Calls back when sound moves to another output, like headphones being plugged in.
    static func onOutputChange(_ changed: @escaping @MainActor () -> Void) {
        var query = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &query, .main) { _, _ in
            MainActor.assumeIsolated { changed() }
        }
    }

    static func defaultOutput() -> AudioDeviceID? {
        var query = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &query, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    private static func isMuted(_ device: AudioDeviceID) -> Bool? {
        var query = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(device, &query),
              AudioObjectGetPropertyData(device, &query, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    private static func setMuted(_ device: AudioDeviceID, _ muted: Bool) -> Bool {
        var query = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var value = UInt32(muted ? 1 : 0)
        return AudioObjectSetPropertyData(device, &query, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    static func uid(of device: AudioDeviceID) -> String? {
        var query = address(kAudioDevicePropertyDeviceUID)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &query, 0, nil, &size, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }

    private static func device(uid: String) -> AudioDeviceID? {
        var query = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var cfUID = uid as CFString
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &cfUID) { pointer in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &query,
                                       UInt32(MemoryLayout<CFString>.size), pointer, &size, &device)
        }
        return status == noErr && device != 0 ? device : nil
    }
}

// MARK: - Muting only Spotify

/// Silences Spotify's processes with a Core Audio tap whose sound goes to Lyps instead of the
/// speakers. macOS only applies the mute, and only asks for the System Audio Recording permission,
/// once the tap's audio stream is running, so Lyps runs one and discards everything it receives.
/// Matching by bundle ID covers helper processes that play ad audio, even if they start later.
/// The tap and its stream end with Lyps, so sound always comes back if Lyps quits.
///
/// Starting the stream can wait on macOS's permission prompt for as long as it's on screen, so all
/// of this runs on its own queue, in order: a permission check and a mute can never overlap.
final class SpotifyMute: @unchecked Sendable {
    private static let knownBundleIDs = ["com.spotify.client", "com.spotify.client.helper"]

    /// How much sound the tap diverted: proof the mute took hold. Levels only.
    private final class Meter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var peak: Float = 0
        func record(_ list: UnsafePointer<AudioBufferList>) {
            var loudest: Float = 0
            for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list)) {
                guard let data = buffer.mData else { continue }
                let samples = data.assumingMemoryBound(to: Float.self)
                for i in 0..<Int(buffer.mDataByteSize) / MemoryLayout<Float>.size { loudest = max(loudest, abs(samples[i])) }
            }
            lock.lock(); count += 1; peak = max(peak, loudest); lock.unlock()
        }
        var buffers: Int { lock.lock(); defer { lock.unlock() }; return count }
        var summary: String { lock.lock(); defer { lock.unlock() }; return "\(count) buffers, peak \(peak)" }
    }

    private let queue = DispatchQueue(label: "app.lyps.ad-mute")
    // Touched only on `queue`.
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var meter = Meter()
    private var outputUID: String?
    private var muting = false

    /// Whether the user allowed System Audio Recording. Without it a tap runs but silences nothing,
    /// and macOS has no public way to ask. If this one ever goes away, `mute` still notices a tap
    /// that never starts.
    private static let isAllowed: () -> Bool = {
        typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
        let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY)
        guard let symbol = dlsym(tcc, "TCCAccessPreflight") else { return { true } }
        let preflight = unsafeBitCast(symbol, to: Preflight.self)
        return { preflight("kTCCServiceAudioCapture" as CFString, nil) == 0 }
    }()

    /// Mutes Spotify. Calls `failed` if that can't work, so the caller can mute everything instead: at
    /// once without the permission, or after a moment if no sound arrives.
    @MainActor
    func mute(failed: @escaping @MainActor () -> Void) {
        guard Self.isAllowed() else {
            log.notice("ad: no System Audio Recording permission; muting everything instead")
            return failed()
        }
        let meter = Meter()
        queue.async { [self] in
            guard !muting else { return }
            stop() // a permission check might still be running
            muting = start(muting: true, meter: meter)
            if muting { log.notice("ad: muted Spotify") }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard meter.buffers == 0 else { return }
            log.error("ad: Spotify mute isn't receiving audio; muting everything instead")
            MainActor.assumeIsolated { failed() }
        }
    }

    func unmute() {
        queue.async { [self] in
            guard muting else { return }
            log.notice("ad: unmuted Spotify; the tap diverted \(self.meter.summary, privacy: .public)")
            stop()
            muting = false
        }
    }

    /// Rebuilds the mute on the new output if the output changed mid-ad, such as headphones.
    func followDefaultOutput(failed: @escaping @MainActor () -> Void) {
        queue.async { [self] in
            guard muting, let output = SystemMute.defaultOutput(), let uid = SystemMute.uid(of: output),
                  uid != outputUID else { return }
            log.notice("ad: output changed; moving the Spotify mute to it")
            stop()
            muting = start(muting: true, meter: Meter())
            if !muting { DispatchQueue.main.async { MainActor.assumeIsolated { failed() } } }
        }
    }

    /// Runs an unmuted tap for a moment, so macOS asks for the permission now rather than mid-ad.
    func requestPermission() {
        queue.async { [self] in
            guard !muting, start(muting: false, meter: Meter()) else { return }
            Thread.sleep(forTimeInterval: 0.5)
            log.info("ad: permission check, the tap received \(self.meter.summary, privacy: .public)")
            stop()
        }
    }

    private func start(muting: Bool, meter: Meter) -> Bool {
        self.meter = meter
        let description = CATapDescription(stereoMixdownOfProcesses: [])
        description.bundleIDs = Array(Set(Self.knownBundleIDs + TelegramAudio.bundleIDs(withPrefix: "com.spotify.client")))
        description.muteBehavior = muting ? .muted : .unmuted
        description.isPrivate = true
        description.name = "Lyps ad mute"
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr, tap != kAudioObjectUnknown,
              let tapUID = Self.string(tap, kAudioTapPropertyUID),
              let output = SystemMute.defaultOutput(), let outputUID = SystemMute.uid(of: output) else {
            return fail("creating the tap", status)
        }
        self.outputUID = outputUID

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Lyps ad mute",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID, kAudioSubTapDriftCompensationKey: true]],
            kAudioAggregateDeviceTapAutoStartKey: true,
        ]
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device)
        guard status == noErr else { return fail("creating the audio device", status) }

        status = AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, DispatchQueue(label: "app.lyps.ad-mute.io")) { _, input, _, _, _ in
            meter.record(input)
        }
        guard status == noErr else { return fail("creating the audio stream", status) }
        status = AudioDeviceStart(device, ioProc)
        guard status == noErr else { return fail("starting the audio stream", status) }
        return true
    }

    private func fail(_ step: String, _ status: OSStatus) -> Bool {
        log.error("ad: couldn't mute Spotify, \(step, privacy: .public) failed (status \(status, privacy: .public))")
        stop()
        return false
    }

    private func stop() {
        if device != kAudioObjectUnknown {
            if let ioProc {
                AudioDeviceStop(device, ioProc)
                AudioDeviceDestroyIOProcID(device, ioProc)
            }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        (tap, device, ioProc, outputUID) = (AudioObjectID(kAudioObjectUnknown), AudioObjectID(kAudioObjectUnknown), nil, nil)
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var query = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &query, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
