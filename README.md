<p align="center">
  <img src="docs/icon.png" width="128" alt="Lyps app icon: a glass pill holding a bright line and a fainter line">
</p>

<h1 align="center">Lyps</h1>

<p align="center">
  Live lyrics for Spotify and Telegram, in a small glass island on your Mac.
</p>

<p align="center">
  <a href="https://github.com/ausdavoud/lyps/releases/latest"><img src="https://img.shields.io/github/v/release/ausdavoud/lyps?style=for-the-badge&label=Download&color=d92b2b" alt="Download the latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-3a3a3c?style=for-the-badge" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/license-MIT-3a3a3c?style=for-the-badge" alt="MIT license">
</p>

<p align="center">
  <img src="docs/screenshots/hero.webp" alt="A MacBook with a dark red wallpaper. Under the menu bar, the Lyps island shows Bob Dylan's album cover, the line being sung and the next line">
</p>

Play a song, and Lyps shows the line being sung with the next one beneath it. It stays above your windows on every desktop, full-screen apps included, and never takes focus from what you're doing. When the music stops, it goes away.

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/pet-sounds.webp" alt="The island over a photo of green hills, with the cover of Pet Sounds"></td>
    <td width="50%"><img src="docs/screenshots/persian.webp" alt="The island over a colorful wallpaper, with a Persian song aligned to the right"></td>
  </tr>
  <tr>
    <td align="center">Real Liquid Glass, tinted by the album cover</td>
    <td align="center">Persian, Arabic and Hebrew read from the right</td>
  </tr>
</table>

## The whole song, one click away

<p align="center">
  <img src="docs/screenshots/lyrics-window.webp" width="800" alt="The Lyrics window in the colors of the Pet Sounds cover, with the line being sung highlighted and buttons to find, edit and time lyrics">
</p>

Click the island to read along. If something's missing or off, fix it right there:

- **Find lyrics.** Pick another version from LRCLIB, NetEase or lyrics.ovh, or search the web and paste.
- **Write your own.** Edit any line, or type the whole song.
- **Time them by tapping.** Press Space as each line begins.
- **Nudge the timing.** Lyrics early or late? Lyps remembers the fix for that song.
- **Share them.** Publish your version to LRCLIB, so others get it too.

## Made to stay out of the way

<p align="center">
  <img src="docs/screenshots/settings.webp" width="800" alt="The Lyrics tab of the Settings window, with switches for Spotify, Telegram, artwork, the next line and searching other sites">
</p>

- **Mutes Spotify ads**, if you want it to. [Only Spotify, or everything](#muting-spotify-ads).
- **Quiet.** It lives in the menu bar with no Dock icon, and wakes only when the next line is due.
- **Yours to set up.** Each source, the artwork, the next line and every shortcut can be changed or turned off.
- **Private.** No account and no analytics. [See what it sends](#privacy).

## Download

**[Download the latest Lyps.dmg](https://github.com/ausdavoud/lyps/releases/latest)**. It needs macOS 26 or later.

Lyps is free and isn't notarized by Apple, which requires a paid developer account. macOS will block it the first time, so you approve it once in System Settings:

1. Open the DMG and **drag Lyps into Applications**. Do this before opening it, or Lyps can't read what's playing.
2. Open Lyps from Applications. macOS says it can't verify the app. Click **Done**, not Move to Trash.
3. Open **System Settings → Privacy & Security** and scroll down to the **Security** section.
4. Next to the message about Lyps, click **Open Anyway**, then confirm with your password or Touch ID.

Look for the music note icon in your menu bar, then play a song. You won't be asked again.

To check your download first, compare `shasum -a 256 Lyps-*.dmg` with the checksum on the release page. If you'd rather not bypass the warning at all, [build it yourself](#build-from-source).

## Muting Spotify ads

Off by default. Turn it on in **Settings → Ads**:

| Mode | Mutes | macOS asks for |
|---|---|---|
| Mute Spotify | Spotify alone; everything else keeps playing | **System Audio Recording** |
| Mute all sound | Your Mac's output, during the ad | Nothing |

- **How it knows.** Spotify announces every track change to the apps on your Mac, with the track's ID, and an ad's ID says it's an ad. So there's no guessing from names or lengths. The one exception is an ad that was already playing when Lyps opened, which is recognized by having no album and being short.
- **System Audio Recording** is how macOS lets an app silence another app. Lyps receives Spotify's sound during the ad and discards it; nothing is saved, analyzed or sent anywhere. macOS asks again after each Lyps update, because the app isn't signed with a paid Apple account.
- Without that permission, ads mute all sound instead.
- Pausing an ad unmutes until it plays again. Switching outputs mid-ad, like plugging in headphones, moves the mute along. If Lyps quits in the middle of an ad, your sound is restored the next time it opens.

## Privacy

**What leaves your Mac:**

| What | Where | When |
|---|---|---|
| Title, artist, album and length | [LRCLIB](https://lrclib.net) | A song plays |
| Title and artist | NetEase Cloud Music and [lyrics.ovh](https://lyrics.ovh) | You press Find Lyrics, or LRCLIB has nothing and you turned on **Search other sites** (off by default) |
| A check for the latest version | GitHub | You ask, or once a day if you turn that on |
| Your version of a song's lyrics | LRCLIB, where it's public | You click Publish and confirm |

**What stays on your Mac:** lyrics from LRCLIB are cached in `~/Library/Caches/Lyps`. Your own versions are kept in `~/Library/Application Support/Lyps/Timed`, where macOS won't clear them. Your settings and timing nudges are in your preferences.

**Permissions:** none, unless you choose to mute only Spotify. Lyps can't read your screen or your keystrokes; its shortcuts use a system API that only reports the key combinations it registered.

**Telegram voice messages** are never looked up. Telegram reports them with the date as the title and the sender as the artist, so Lyps skips anything shaped like that. A song with both words and a clock time in its title, like "11:11 (Acoustic)", gets no lyrics as a result. After a voice message, Lyps checks whether Telegram is producing sound, which tells it nothing about what the sound is.

**Lyrics from other sites** belong to their publishers. Lyps shows them until you quit, and never saves or publishes them. If you edit or paste some, your version is kept on this Mac, but can't be published either.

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
- **Pictures:** real captures of the app, with a drawn MacBook and menu bar. The wallpapers belong to their makers. The covers of [Bob Dylan](https://commons.wikimedia.org/wiki/File:Bob_Dylan_-_Bob_Dylan.gif), [Pet Sounds](https://commons.wikimedia.org/wiki/File:Pet_Sounds_(color_corrected).jpg) and [Molla Mamad Jan](https://commons.wikimedia.org/wiki/File:Molla_Mamad_Jan_vinyl_front_cover.jpg) come from Wikimedia Commons, which lists them as public domain. The songs are traditional, and their words were put in for the pictures, not taken from LRCLIB.

## License

[MIT](LICENSE)
