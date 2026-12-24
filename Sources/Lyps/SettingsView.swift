import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The usual macOS settings window: tabs in the toolbar, each a grouped form.
@MainActor
func makeSettingsWindow(settings: Settings, checkForUpdates: @escaping () -> Void, setRecording: @escaping (Bool) -> Void) -> NSWindow {
    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    func add(_ title: String, _ symbol: String, _ pane: some View) {
        let host = NSHostingController(rootView: pane.formStyle(.grouped).scrollDisabled(true)
            .frame(width: 500).fixedSize(horizontal: false, vertical: true))
        host.sizingOptions = .preferredContentSize
        host.title = title
        let item = NSTabViewItem(viewController: host)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        tabs.addTabViewItem(item)
    }
    add("General", "gearshape", GeneralPane(settings: settings, checkForUpdates: checkForUpdates))
    add("Lyrics", "quote.bubble", LyricsPane(settings: settings))
    add("Ads", "speaker.slash", AdsPane(settings: settings))
    add("Shortcuts", "command", ShortcutsPane(settings: settings, setRecording: setRecording))

    let window = NSWindow(contentViewController: tabs)
    window.styleMask = [.titled, .closable]
    window.toolbarStyle = .preference
    window.isReleasedWhenClosed = false
    return window
}

private struct GeneralPane: View {
    @Bindable var settings: Settings
    let checkForUpdates: () -> Void

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.enabled) {
                    Text("Lyps")
                    Text("Off, it doesn't read what's playing or send anything.")
                }
            }
            Section {
                Toggle(isOn: $settings.autoShow) {
                    Text("Show lyrics when a song plays")
                    Text("Hiding them lasts until the next song.")
                }
                Toggle("Keep above other windows", isOn: $settings.alwaysOnTop)
            }
            Section {
                Toggle(isOn: $settings.checkForUpdates) {
                    Text("Check for updates daily")
                    Text("Asks GitHub for the latest version. Nothing is installed by itself.")
                }
                LabeledContent("Version \(Updates.currentVersion)") {
                    Button("Check Now", action: checkForUpdates)
                }
            }
        }
    }
}

private struct LyricsPane: View {
    @Bindable var settings: Settings

    var body: some View {
        Form {
            Section("Follow songs in") {
                Toggle(isOn: $settings.spotify) { AppLabel(name: "Spotify", source: .spotify) }
                Toggle(isOn: $settings.telegram) { AppLabel(name: "Telegram", source: .telegram) }
            }
            Section("On the island") {
                Toggle("Artwork", isOn: $settings.showArtwork)
                Toggle("Next line", isOn: $settings.showNextLine)
            }
            Section {
                Toggle(isOn: $settings.otherSources) {
                    Text("Search other sites when LRCLIB has nothing")
                    Text("NetEase and lyrics.ovh. Their lyrics are only shown, never saved or published.")
                }
            } header: {
                Text("Finding lyrics")
            } footer: {
                Text("Titles and artists of playing songs are sent to LRCLIB, and to these sites if you turn them on or press Find Lyrics. Telegram voice messages never are.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct AppLabel: View {
    let name: String
    let source: Source

    var body: some View {
        HStack(spacing: 8) {
            if let app = source.bundleIDs.lazy.compactMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:)).first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 22, height: 22)
            }
            Text(name)
        }
    }
}

private struct AdsPane: View {
    @Bindable var settings: Settings

    var body: some View {
        Form {
            Section {
                Picker("When Spotify plays an ad", selection: $settings.adMute) {
                    choice("Do nothing", "Ads play as usual.").tag(AdMuteMode.off)
                    choice("Mute Spotify", "Everything else keeps playing.").tag(AdMuteMode.app)
                    choice("Mute all sound", "Mutes your Mac until the ad ends.").tag(AdMuteMode.system)
                }
                .pickerStyle(.radioGroup)
            } footer: {
                Text("Muting only Spotify needs the System Audio Recording permission, which macOS asks for again after each update. Lyps discards the sound; it doesn't record or listen. Without the permission, ads mute all sound instead.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func choice(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }
}

private struct ShortcutsPane: View {
    @Bindable var settings: Settings
    /// Pauses global shortcuts while recording, so the old combination can be pressed again.
    let setRecording: (Bool) -> Void

    var body: some View {
        Form {
            Section {
                row("Show or hide lyrics", $settings.toggleLyricsShortcut, .toggleLyrics, "lyrics")
                row("Turn Lyps on or off", $settings.togglePowerShortcut, .togglePower, "power")
            }
            Section {
                row("Lyrics earlier", $settings.lyricsEarlierShortcut, .lyricsEarlier, "earlier")
                row("Lyrics later", $settings.lyricsLaterShortcut, .lyricsLater, "later")
            } header: {
                Text("Timing")
            } footer: {
                Text("Each press moves the lyrics by a quarter of a second, and Lyps remembers it for the song.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func row(_ title: String, _ shortcut: Binding<Shortcut>, _ fallback: Shortcut, _ name: String) -> some View {
        ShortcutRow(title: title, shortcut: shortcut, fallback: fallback,
                    failed: settings.shortcutFailures.contains(name), setRecording: setRecording)
    }
}

private struct ShortcutRow: View {
    let title: String
    @Binding var shortcut: Shortcut
    let fallback: Shortcut
    let failed: Bool
    let setRecording: (Bool) -> Void

    @LocalState private var recording = false
    @LocalState private var monitor: Any?

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if shortcut != fallback, !recording {
                    Button("Reset", systemImage: "arrow.counterclockwise") { shortcut = fallback }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .help("Back to \(fallback.display)")
                }
                Button(action: toggleRecording) {
                    Text(recording ? "Press keys…" : shortcut.display).monospacedDigit().frame(minWidth: 72)
                }
                .tint(recording ? .accentColor : nil)
                .accessibilityLabel("\(title): \(shortcut.display). Change shortcut.")
            }
        } label: {
            Text(title)
            if failed { Text("Already used by another app or another Lyps shortcut.").foregroundStyle(.red) }
        }
        .onDisappear(perform: stopRecording)
    }

    private func toggleRecording() {
        recording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        recording = true
        setRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == kVK_Escape {
                stopRecording()
            } else if let new = Shortcut(event: event) {
                shortcut = new
                stopRecording()
            }
            return nil
        }
    }

    private func stopRecording() {
        guard recording else { return }
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        setRecording(false)
    }
}
