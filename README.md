<p align="center">
  <img src="docs/icon/AppIcon-rounded.png" width="140" alt="Spool icon">
</p>

<h1 align="center">Spool</h1>

<p align="center">
  A native SwiftUI YouTube Music and YouTube client for iPhone, iPad and Mac.<br>
  One codebase, two native layouts, background playback that keeps going.
</p>

---

Spool is an unofficial, open-source **YouTube Music and YouTube** client for **iPhone, iPad and
Mac**, built from a single SwiftUI codebase. The interface is fully native (Liquid Glass, iOS 26 / macOS 26), while
playback is delegated to the real YouTube Music and YouTube web players. That
gives you background playback, lock-screen and AirPods controls, and an Apple Music-like
interface, with your own account. A switch in the navigation bar (sidebar on Mac)
turns the same app into a YouTube client: feeds, Shorts, comments and a native video player.

> **Disclaimer** – Not affiliated with, endorsed by, or sponsored by YouTube or Google. It uses
> undocumented endpoints that can change at any time. Use it with your own account and at your
> own risk.

## Screenshots

One app, two sources: the switch at the top goes from YouTube Music to YouTube. All captures are in
guest mode.

### iPhone &amp; iPad

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/ios-music.png" alt="Music home on iPhone" width="200"></td>
    <td align="center"><img src="docs/screenshots/ios-music-player.png" alt="Music player on iPhone" width="200"></td>
    <td align="center"><img src="docs/screenshots/ios-youtube.png" alt="YouTube home on iPhone" width="200"></td>
    <td align="center"><img src="docs/screenshots/ios-youtube-player.png" alt="YouTube player on iPhone" width="200"></td>
  </tr>
  <tr>
    <td align="center"><sub><b>Music home</b></sub></td>
    <td align="center"><sub><b>Music player</b></sub></td>
    <td align="center"><sub><b>YouTube home</b></sub></td>
    <td align="center"><sub><b>YouTube player</b></sub></td>
  </tr>
</table>

### Mac

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/mac-music.png" alt="Music home on Mac" width="280"></td>
    <td align="center"><img src="docs/screenshots/mac-youtube.png" alt="YouTube home on Mac" width="280"></td>
    <td align="center"><img src="docs/screenshots/mac-youtube-player.png" alt="YouTube player on Mac" width="280"></td>
  </tr>
  <tr>
    <td align="center"><sub><b>Music home</b></sub></td>
    <td align="center"><sub><b>YouTube home</b></sub></td>
    <td align="center"><sub><b>YouTube player</b></sub></td>
  </tr>
</table>

## Download

The macOS app (macOS 26, Apple silicon and Intel) and an iPhone / iPad `.ipa` are built automatically every day, when the changes merged into `develop` are shipped to `main`. Grab the latest files from [Releases](https://github.com/emoonadev/Spool/releases/latest).

- **Mac:** open the DMG and drag Spool to Applications.
- **iPhone / iPad:** no Xcode needed, see [Install on iPhone without Xcode](#install-on-iphone-without-xcode).

The Mac app is signed with a Developer ID and notarized by Apple, so it opens like any other app. If a release's notes say it is **not notarized** (built without the signing keys), right-click Spool and choose **Open** the first time (or go to System Settings → Privacy &amp; Security → **Open Anyway**), or run `xattr -dr com.apple.quarantine /Applications/Spool.app`.

## Install on iPhone without Xcode

You do not need Xcode, a developer account or any coding. Spool is not on the App Store, so you
install the `.ipa` file from [Releases](https://github.com/emoonadev/Spool/releases/latest) with a
free sideloading app, which signs it with your own Apple ID.

**What you need:** an iPhone or iPad on iOS 26, a Mac or Windows PC, a USB cable, and an Apple ID
(a free one is fine).

### 1. Turn on Developer Mode on the iPhone (one time)

*Settings → Privacy & Security → Developer Mode*, switch it on and restart when asked. The switch
only appears after you first try to install an app with one of the tools below.

### 2. Install the app

Pick **one** tool.

**Option A: Sideloadly** (simplest, nothing stays running)

1. Install [Sideloadly](https://sideloadly.io) on your Mac or PC.
2. Plug in the iPhone and tap **Trust** on it if asked.
3. Download `Spool-<version>-iOS.ipa` from Releases and drag it onto Sideloadly.
4. Type your Apple ID, then click **Start** and enter your password if asked.
5. On the iPhone, open *Settings → General → VPN & Device Management*, tap your Apple ID and
   choose **Trust**.
6. Open Spool.

**Option B: AltStore or SideStore** (refreshes itself every week while your computer is on)

1. Follow the setup guide for [AltStore](https://faq.altstore.io) or
   [SideStore](https://docs.sidestore.io) to get the store app on your iPhone.
2. Download `Spool-<version>-iOS.ipa` on the iPhone (from Releases in Safari).
3. Open it with AltStore / SideStore (Share → AltStore), or use **My Apps → +** and pick the file.
4. Trust your Apple ID in *Settings → General → VPN & Device Management*, then open Spool.

### 3. Keep it working

With a free Apple ID the app stops opening after **7 days**. Repeat step 2 (or let AltStore /
SideStore refresh it) to keep it going. Your sign-in and settings stay. Free accounts are also
limited to three sideloaded apps at once.

### Troubleshooting

- *"Untrusted Developer"*: do step 5 / 4 above (trust your Apple ID in *VPN & Device Management*).
- *Developer Mode is missing*: try installing once, then check *Privacy & Security* again.
- *Install fails with an App ID limit message*: free accounts allow a few new App IDs per week.
  Wait a few days or remove another sideloaded app.
- CarPlay is not available in sideloaded apps (see [Known limitations](#known-limitations)).

Comfortable with Xcode? Build it yourself, see [Build and run](#build-and-run).

## Features

### Music on iPhone &amp; iPad

- **Home, Discover, Collections, Search** tabs in the Apple Music layout, with the mini player as the
  tab bar accessory (full pill, compact inline when the bar minimizes).
- **Discover:** Explore, Charts, Moods & genres, New, Podcasts.
- **Podcasts:** a Podcasts page with your saved shows, then YouTube Music's podcasts page where
  your account has it, or else the podcast shelves of Home (suggestions) and Explore (popular
  episodes); empty shelves are never shown. Show pages (description, save to library, newest
  episodes with date, duration and listening progress), podcast and episode filters in Search,
  podcasts on artist pages. Episodes play on their own, without a radio queue.
- **Collections:** Library (playlists, albums, artists, saved podcasts), Liked music, History.
- **Detail pages** for playlists, albums and artists (top songs, discography, related artists, follow, radio, shuffle, your listening stats).
- **Describe a Mix** (iOS, iPadOS and macOS; *Home → My Mixes → New Mix → Describe*): write a sentence such as "calm
  music for night driving, Hebrew and French". Apple Intelligence, on the device, turns it into
  playlist searches; the app picks 25 songs (50 if you ask for a long mix) from those playlists'
  tracks, by the requested languages, with the artists you name. Remove songs, then *Save* or
  *Create and Play*: nothing is written before. The mix is a private playlist; *Regenerate* asks
  Apple Intelligence again with the same sentence, and *Edit Mix…* changes its name, sentence or
  length. Needs a device with Apple Intelligence turned on; on other devices *New Mix* only
  offers picking artists.
- **Author links:** the subtitle of a cover or result opens its artist, playlist owner, podcast
  channel or show (an artist mix offers each of its artists); in the player, the author of a
  podcast episode opens its show.
- **Now Playing** modelled on Apple Music: artwork-tinted background, scrubber, system volume,
  like, lyrics, AirPlay, queue (jump to, remove, drag to reorder), shuffle and repeat.
- **Background playback:** keeps going locked, advances through the queue, lock-screen / Control
  Center / AirPods next-previous, native Now Playing card.
- **Recovery:** web content termination, stuck streams and network changes bring playback back
  to the same track and position; the last session is restored after a cold start.
- **Account:** Google sign-in, brand-account switching, avatar in the navigation bar.
- **Siri and Shortcuts:** play a playlist, search and play, start a radio, like the current song;
  chain them with Shazam's *Recognise Music* or a Clock alarm. Visual Intelligence results on
  Apple Intelligence iPhones.
- **Settings:** audio quality, content language, haptics, ad skipping (on by default, can be turned off).
- **Localized** in English and French.

### YouTube (iPhone, iPad and Mac)

- **Music / YouTube switch:** each source keeps its own tabs and navigation; playback never stops
  when switching. Only one of music or video plays at a time.
- **Home** with topic chips and a Shorts shelf, **Explore** (Live, News, Sports, Learning,
  Fashion & Beauty), **Subscriptions** (your channels, new-upload dots, their latest videos),
  **Library** (History by day, Watch Later, Liked videos, your playlists), **Search** with
  suggestions, filters and recent searches.
- **Video player** with native controls drawn over the picture: Up Next with autoplay, playlists
  played in order, landscape / full screen, quality, captions and speed (remembered), Picture in
  Picture (the system's on iPhone and iPad, a floating window on Mac), background audio and
  lock-screen controls.
- **Shorts** in a vertical pager that loops each short, with likes, comments and share.
- **Channel and playlist pages**, with Subscribe, Play and Shuffle; a channel shows its Videos,
  Shorts and Playlists. The channel name under any video or playlist opens its page.
- **Comments:** Top or Newest, threads, like and dislike, write, reply, and swipe your own to
  edit or delete.
- **Account actions:** like, dislike, subscribe, save to Watch Later or any playlist (or a new
  one), remove from watch history.
- **Links:** a YouTube link pasted in Search opens the video, Short, channel or playlist; Spool also
  answers `spool://open?url=<link>` (Shortcuts, bookmarks) and, on Mac, *File → Open YouTube Link
  from Clipboard*.

### Music on Mac

The `KasetMac` target shares the InnerTube client, playback engine and feature screens with
iOS, with a desktop layout:

- Sidebar navigation (Search, Home, Discover with Podcasts, Collection, your playlists) and account switcher.
- Author links: click the subtitle of a cover or the artist in the player bar to open the artist,
  channel or podcast show.
- Player bar at the bottom of the content, with like, AirPlay, shuffle, repeat and volume.
- Lyrics and queue in a panel on the right.
- Paging arrows on horizontal shelves, keyboard and trackpad friendly.
- Song change notifications: a banner with the title, artist and artwork each time the song
  changes, skipped or played through (on by default, Settings → Playback).
- Menu bar player (macOS only): an icon in the menu bar opens a panel with what plays, the
  seek lane, transport, volume, the next five entries (play one, or "Show Full Queue") and a way
  back to the window, even when it is closed. Turn it off in Settings → General.

## How it works

```
 SwiftUI screens ──commands──▶ WebPlayer ──JS──▶ music.youtube.com (hidden web view)
        ▲                          │                         │
        └────── PlaybackState ◀────┴──── page events ◀───────┘
```

- The **web view is the single source of truth** for playback and the queue. The native UI never
  keeps its own player state: taps send commands to the page, and what is drawn is the
  `PlaybackState` mirrored from the page's events and heartbeat. YouTube videos play the same
  way in a second web view (`YouTubePlayer`, on `www.youtube.com`, cropped to the picture);
  only one of the two plays at a time.
- **Everything else goes through the InnerTube API** (Home, Search, browse pages, library, ratings),
  authenticated like the web client: Google cookies archived in the Keychain and `SAPISIDHASH`
  request signing.

```
Sources/
  App/        entry point, environment, preferences, localization, assets
  Auth/       cookie archive (Keychain), login, SAPISIDHASH, account switching
  Core/       InnerTube client, models, parsers (adapted from Kaset macOS)
  Playback/   WebPlayer, page scripts, state, Now Playing, audio session
  Features/   Home, Discover, Collections, Search, Detail, Now Playing, YouTube, Settings, Shell
  Mac/        macOS shell: main window, sidebar, player bar, side panel
  Debug/      log and diagnostic screens
Tests/        parsers (sanitized fixtures), auth, playback state
docs/         screenshots, spike findings
```

See [`docs/spike-findings.md`](docs/spike-findings.md) for the evidence behind the playback
approach (background playback, keep-alive, lock-screen controls).

## Requirements

- Xcode 26
- An iOS 26 device (iPhone or iPad), and/or a Mac running macOS 26
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- A Google account for your library and subscriptions (optional; Premium is not required)

## Build and run

```bash
git clone https://github.com/emoonadev/Spool.git
cd Spool
xcodegen generate
open KasetiOS.xcodeproj
```

- **iOS:** choose the `KasetiOS` scheme, select your team under **Signing & Capabilities**,
  pick your iPhone, and run.
- **macOS:** choose the `KasetMac` scheme and run on *My Mac*. It is ad-hoc signed, so no team
  is needed.

Run `xcodegen generate` again whenever files are added or removed (for example after a pull);
the Xcode project is generated and not committed.

### Sideloading with a free Apple ID

The app is meant to be sideloaded, not distributed through the App Store (if you do not have
Xcode, see [Install on iPhone without Xcode](#install-on-iphone-without-xcode)):

- A **free Apple ID** works, but the provisioning profile expires after **7 days** and you can
  have a limited number of apps and App IDs; re-run from Xcode to renew it.
- A paid developer account lifts these limits (profiles last a year).
- Change the bundle identifier (`dev.emoona.kaset` in `project.yml`) to one you own.
- Background audio uses the standard `audio` background mode; no special entitlement is needed.
- CarPlay needs an entitlement that sideloaded builds cannot have, so it is not supported.

### Tests

```bash
xcodebuild test \
  -project KasetiOS.xcodeproj -scheme KasetiOS \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

Parser tests run against sanitized fixtures. Never commit cookies, tokens or captured
personal responses; fixtures use placeholders only.

### Live checks

The unit tests use saved responses, so they stay green when YouTube changes something. Once a day,
[`live-checks.yml`](.github/workflows/live-checks.yml) runs the app's real clients, parsers, page
scripts and players against YouTube and YouTube Music, on iOS and macOS. While something is broken,
one issue labelled `live-checks` stays open: it is commented when the failures change and closes
when everything works again. Results that prove nothing (network, bot check) are `unknown` and do
not raise an alert on their own.

The signed-in checks use a dedicated **test** Google account, and refuse to go further with any
other one. They like, subscribe, save, edit
playlists and comment (only on that account's own unlisted video), read each change back, and undo
it. Run
`.github/scripts/live-login.sh` on a Mac to sign it in, and again when the issue says *reconnect*.
Run the checks on GitHub rather than on your own Mac: their test host is the app itself, with its
settings and Keychain. Only runs of `develop` use the test account; pull requests are checked as a
guest.

### Releases

Every day, [`sync-main.yml`](.github/workflows/sync-main.yml) fast-forwards `main` to `develop` when
CI is green and triggers [`release.yml`](.github/workflows/release.yml). It builds the Mac app,
re-signs it with a Developer ID certificate (hardened runtime, secure timestamp), notarizes and
staples the app and the DMG, and builds the unsigned iOS `.ipa`. The signing steps live in
[`.github/scripts/macos-sign.sh`](.github/scripts/macos-sign.sh). Without the signing secrets the
release falls back to an ad-hoc, non-notarized Mac build, and the release notes say so. Dry runs
(*Release* with `dry_run`) follow the same rule, so they test the signing setup without releasing.

Add these as repository secrets (Settings → Secrets and variables → Actions). Set all six or none:
a partial set fails the release.

| Secret | Content |
| --- | --- |
| `MACOS_CERT_P12_BASE64` | Developer ID Application certificate and its private key, exported as .p12, base64 |
| `MACOS_CERT_PASSWORD` | the .p12 export password |
| `APPLE_TEAM_ID` | 10-character Team ID (developer.apple.com → Account → Membership details) |
| `NOTARY_KEY_ID` | App Store Connect API key ID |
| `NOTARY_ISSUER_ID` | App Store Connect API issuer ID |
| `NOTARY_KEY_P8_BASE64` | the downloaded `AuthKey_<ID>.p8`, base64 |

- **Certificate.** Only the Account Holder can create a Developer ID Application certificate: Xcode
  → Settings → Accounts → Manage Certificates → **+** → Developer ID Application (or the
  Certificates page on developer.apple.com with a CSR from Keychain Access). In Keychain Access,
  *My Certificates*, select the certificate **with its private key**, Export → .p12, set a password.
  Then `base64 -i DeveloperID.p12 | gh secret set MACOS_CERT_P12_BASE64`.
- **API key.** App Store Connect → Users and Access → Integrations → App Store Connect API → Team
  Keys → **+**, access **Developer**. Note the Key ID and the Issuer ID, and download the .p8 (only
  once): `base64 -i AuthKey_XXXX.p8 | gh secret set NOTARY_KEY_P8_BASE64`.
- Never commit the .p12 or the .p8, and delete the local copies once they are stored.

See the [roadmap](ROADMAP.md) for what is planned next.

## Known limitations

- Playback depends on selectors and behaviour of the YouTube Music web page. Shuffle/repeat
  state, queue jump/remove and "add to queue" are best effort and can break when the page changes.
- Queue reordering works by rewriting the affected part of the queue through the page's own menus (the page has no reorder primitive), so moving an entry far down the queue is slow.
- Scrobbling is out of scope for the macOS app for v1.
- Describe a Mix does not understand sentences written in Hebrew or in other languages the
  on-device model does not support. Write in English or French (or another supported language);
  asking for music in any language, such as Hebrew songs, works.
- Regenerating a described mix, or changing its sentence or length, needs Apple Intelligence;
  without it the mix still plays, and can be renamed or deleted. Tapping a song before the mix
  is saved starts a radio from that song.
- YouTube videos play in the real `www.youtube.com` page: like music, they depend on its
  behaviour, and ads that YouTube stitches into the stream may not be skippable (Settings →
  Developer → Log records what the player shows during an ad).
- iOS does not let apps claim `youtube.com` links: open them from Search (paste) or with a
  `spool://` link rather than from Safari or Messages directly.
- Podcast episodes resume where YouTube Music left them, but the progress shown on show pages is
  the one YouTube Music reports when the page loads; it does not move while an episode plays.
- Ad skipping is on by default and may go against YouTube's terms of service; it can be turned off in Settings.

## Contributing

Issues and pull requests are welcome. A few ground rules: verify an endpoint against the real
service (or Kaset's `api-explorer`) before writing a parser, keep the web view as the source of
truth for playback, and never put cookies, tokens or personal responses in code, logs or fixtures.

Read [`AGENTS.md`](AGENTS.md) before opening a pull request (`CLAUDE.md` points to the same
file): every feature ships on both iOS and macOS unless explicitly scoped to one platform, every
PR sets the version in `project.yml` (minor for a feature, patch for a fix or an improvement), and
everything is written in English.

## Acknowledgements

- [**Kaset for macOS**](https://github.com/sozercan/kaset) by Sertaç Özercan – the project this
  one is inspired by and adapted from. Thank you.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## License

[MIT](LICENSE). Portions adapted from Kaset for macOS are covered by its MIT license, reproduced
in the same file.
