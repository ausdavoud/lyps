<p align="center">
  <img src="docs/icon.png" width="160" alt="Lyps app icon: a glass pill holding a bright line and a fainter line">
</p>

<h1 align="center">Lyps</h1>

<p align="center">
  Synced lyrics in a small Liquid Glass island, floating above whatever you're doing.
</p>

<p align="center">
  <a href="https://github.com/ausdavoud/lyps/releases/latest"><img src="https://img.shields.io/github/v/release/ausdavoud/lyps?label=download&color=7c4dff" alt="Download the latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license">
</p>

<p align="center">
  <img src="docs/screenshots/macbook-dusk.png" alt="A MacBook showing the Lyps island just below the menu bar, with artwork, the current lyric line and a dimmer next line">
</p>

Play a song in Spotify or Telegram and Lyps shows the current line, with the next one beneath it. It never takes focus from the app you're using, and it gets out of the way when the music stops.

<table>
  <tr>
    <td><img src="docs/screenshots/daylight.png" alt="The island staying readable on a bright pastel wallpaper"></td>
    <td><img src="docs/screenshots/forest.png" alt="A Persian lyric aligned to the right in the island"></td>
  </tr>
  <tr>
    <td align="center">Readable on bright wallpapers</td>
    <td align="center">Right-to-left lyrics</td>
  </tr>
</table>

<details>
  <summary>More screenshots</summary>
  <br>
  <img src="docs/screenshots/macbook-daylight.png" alt="A MacBook with a bright pastel wallpaper and the Lyps island under the menu bar">
  <img src="docs/screenshots/macbook-forest.png" alt="A MacBook with a green wallpaper and the Lyps island showing a Persian lyric aligned to the right">
  <img src="docs/screenshots/dusk.png" alt="Close-up of the Lyps island over a colorful wallpaper">
</details>

<sub>Real captures of the app running on an M1 MacBook. The wallpapers and menu bar are generated to keep the desktop private, and the lyrics are placeholder lines written for these screenshots.</sub>

## Features

- **Real Liquid Glass.** Uses Apple's native `glassEffect`, lightly tinted with the song's artwork.
- **Synced line by line.** Each line slides up into place as it's sung.
- **Spotify and Telegram.** Both are on by default, and each can be turned off.
- **Fix the timing yourself.** Lyrics running early or late? Nudge them, and Lyps remembers that for the song.
- **Everything is switchable.** Always-on-top, auto-show, artwork, next line, each source and every shortcut.
- **Small and quiet.** A menu bar app with no Dock icon. It wakes only when the next line is due instead of polling.
- **Right-to-left aware.** Persian, Arabic and Hebrew lines align to the right.
- **On every desktop.** The island follows you between desktops and over full-screen apps.
- **Mutes Spotify ads.** Optional: silence everything, or only Spotify, while an ad plays. Sound comes back when the ad ends.
- **A window for the whole song.** Click the island to read along. If the lyrics are missing or wrong, press Find Lyrics to pick others, from LRCLIB or other sites.
- **Your own lyrics.** Edit, type or paste lyrics, and time them by tapping Space along with the song. Your version stays on this Mac, and you can publish it to LRCLIB to share it.
- **Check for updates.** From the menu anytime, or automatically once a day if you turn it on.

<p align="center">
  <img src="docs/screenshots/lyrics.png" width="420" alt="The Lyrics window: the whole song over its artwork's colors, with the line being sung highlighted and buttons to find, edit and time lyrics">
</p>

## Download

**[Download the latest Lyps.dmg](https://github.com/ausdavoud/lyps/releases/latest)**. It needs macOS 26 or later.

Lyps is free and isn't notarized by Apple, which requires a paid developer account. macOS will block it the first time, so you approve it once in System Settings:

1. Open the DMG and **drag Lyps into Applications**. Do this before opening it, or Lyps can't read what's playing.
2. Open Lyps from Applications. macOS says it can't verify the app. Click **Done**, not Move to Trash.
3. Open **System Settings → Privacy & Security** and scroll down to the **Security** section.
4. Next to the message about Lyps, click **Open Anyway**, then confirm with your password or Touch ID.

Look for the music note icon in your menu bar, then play a song. You won't be asked again.

To check your download first, compare `shasum -a 256 Lyps-*.dmg` with the checksum on the release page. If you'd rather not bypass the warning at all, [build it yourself](#build-from-source).

## Settings and privacy

**Lyps asks for no special permissions** unless you turn on ad muting. You won't need to allow it under Accessibility, Input Monitoring, Screen Recording or Microphone, and it can't read your screen or your keystrokes. Its shortcuts use a system API that only reports the key combinations it registered. After a Telegram voice message, it checks whether Telegram is producing sound, which tells it nothing about what the sound is.

**What leaves your Mac:**

- The title, artist, album and duration of playing songs go to [LRCLIB](https://lrclib.net) to find lyrics.
- When you press Find Lyrics, the title and artist also go to NetEase Cloud Music and [lyrics.ovh](https://lyrics.ovh). In **Settings → Lyrics** you can let Lyps ask them by itself whenever LRCLIB has nothing; that's off by default.
- If you turn on automatic update checks, Lyps asks GitHub once a day for the latest version.
- Lyrics are published to LRCLIB only when you click Publish and confirm. What you publish is public.

There's no account and no analytics.

**What stays on your Mac:** lyrics from LRCLIB are cached in `~/Library/Caches/Lyps`; your own versions are kept in `~/Library/Application Support/Lyps/Timed`, where macOS won't clear them; and your settings and timing nudges are saved in your preferences.

**Lyrics from other sites** belong to their publishers. Lyps shows them until you quit, and never saves or publishes them. If you edit or paste some, your version is kept on this Mac, but can't be published either.

| Source | Default | What to know |
|---|---|---|
| Spotify | On | |
| Telegram | On | Voice messages are never looked up. Telegram reports them with the date as the title and the sender as the artist, so Lyps skips anything shaped like that. A song with both words and a clock time in its title, like "11:11 (Acoustic)", gets no lyrics as a result. |

You can turn each source off in Settings. Turning Lyps off stops it reading Now Playing and sending anything.

<p align="center">
  <img src="docs/screenshots/settings.png" width="420" alt="The Lyrics tab of the Lyps settings window, with switches for Spotify, Telegram, artwork, the next line and searching other sites">
</p>

### Muting Spotify ads

Off by default. Turn it on in **Settings → Ads**:

| Mode | Mutes | macOS asks for |
|---|---|---|
| Mute Spotify | Spotify alone; everything else keeps playing | **System Audio Recording** |
| Mute all sound | Your Mac's output, during the ad | Nothing |

- **How it knows.** Spotify announces every track change to the apps on your Mac, with the track's ID, and an ad's ID says it's an ad. So there's no guessing from names or lengths. The one exception is an ad that was already playing when Lyps opened, which is recognized by having no album and being short.
- **System Audio Recording** is how macOS lets an app silence another app. Lyps receives Spotify's sound during the ad and discards it; nothing is saved, analyzed or sent anywhere. macOS asks again after each Lyps update, because the app isn't signed with a paid Apple account.
- Without that permission, ads mute all sound instead.
- Pausing an ad unmutes until it plays again. Switching outputs mid-ad, like plugging in headphones, moves the mute along. If Lyps quits in the middle of an ad, your sound is restored the next time it opens.

## Shortcuts

| Action | Default |
|---|---|
| Show or hide lyrics | `⌥L` |
| Turn Lyps on or off | `⌃⇧⌘L` |
| Show lyrics earlier (0.25s) | `⌥[` |
| Show lyrics later (0.25s) | `⌥]` |

You can change any of these in Settings. Hiding the lyrics lasts until the next song; to keep them hidden, turn off **Show lyrics when a song plays**. While Lyps is running, these key combinations no longer type their usual characters, so rebind them if you use those characters.

## How it works

```mermaid
flowchart LR
    A["Spotify, Telegram"] --> B["macOS Now Playing"]
    B --> C["Bridge"]
    C --> D["Lyps"]
    E["LRCLIB"] --> D
    D --> F["Glass island"]
```

1. **Reading what's playing.** Since macOS 15.4, third-party apps can't read Now Playing directly. Lyps reaches it through the system's own `perl`, with a [small bridge](Sources/Bridge/PlayerBridge.m). It follows Spotify and Telegram separately, so a video playing in your browser doesn't get in the way.
2. **Finding lyrics.** Lyps asks LRCLIB, a free community lyrics database, and caches the result. Search results must match the title and artist, or the title and nearly the exact length, because wrong lyrics are worse than none. If LRCLIB can't be reached, Lyps says so and keeps trying.
3. **Staying in time.** Lyps works out the position from what the player last reported and schedules the next line.

## Known limitations

- **It depends on a workaround.** A macOS update could block the Now Playing bridge. Lyps would then show a warning in its menu until the bridge catches up.
- **Lyric quality varies.** Timings are submitted by volunteers, so some are off, and the nudge shifts a whole song rather than a single verse. Coverage is thinner for less mainstream music, and Telegram files with poor tags match less often.
- **Songs without any lyrics** show their name briefly, then the island hides. Click it to look elsewhere, or to add and time them yourself. Some networks block NetEase, which leaves lyrics.ovh, or searching the web and pasting.
- **Telegram after a voice message.** Telegram resumes the song but stops reporting it to macOS. Lyps keeps the lyrics going from where the song paused, using Telegram's sound to follow pause and play. Seeking in that state isn't tracked until the next track.
- **Spotify ads only.** Ads read by a podcast's host are part of the episode and can't be detected.
- **Mac only for now.** It can't be on the App Store, because the bridge isn't allowed in the sandbox. Builds include Apple Silicon and Intel, but only Apple Silicon has been tested.

## Build from source

You'll need macOS 26 or later and the Command Line Tools. Xcode isn't required, and nothing else is downloaded.

```bash
xcode-select --install
```

```bash
git clone https://github.com/ausdavoud/lyps.git && cd lyps && zsh scripts/bundle.sh
```

```bash
open build/Lyps.app
```

## Development

```bash
zsh scripts/test.sh
```

Use this instead of plain `swift test`, which can lose track of its macro plugin when Xcode isn't installed.

To try the UI without a player, this plays a scripted timeline, including a simulated Telegram voice message:

```bash
swift build && LYPS_BRIDGE="python3 scripts/fake-bridge.py" "$(swift build --show-bin-path)/Lyps"
```

`scripts/release.sh` builds the DMG, and [scripts/make-icon.swift](scripts/make-icon.swift) draws the icon.

## Credits

- Created by [Davoud Nosrati](https://github.com/ausdavoud), built with [Claude](https://claude.com/claude-code) as a contributor.
- [LRCLIB](https://lrclib.net) for the lyrics, and [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), which found the way in through the system's `perl` that Lyps's bridge builds on.
- The island's look was inspired by [Ava](https://github.com/yappologistic/Ava). No code or assets were used.

## License

[MIT](LICENSE)
