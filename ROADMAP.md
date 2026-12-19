# Roadmap

What is shipped, and what comes next. Items are ordered by value for daily use and by cost;
nothing here is a promise. Contributions are welcome: open an issue before starting anything big.

Legend: `[x]` shipped · `[ ]` planned.

## Shipped

- [x] Native SwiftUI shell: Home, Discover, Collections, Search, mini player accessory
- [x] Background playback, lock-screen / AirPods controls, native Now Playing card
- [x] Hidden web player as the single source of truth; native UI only commands and mirrors
- [x] Sign-in, guest mode, brand-account switching, avatar in the navigation bar
- [x] Home, Explore, Charts, Moods (grid), New, Library, Liked music, History
- [x] Playlist, album and artist pages (iOS-style header, now-playing indicator)
- [x] YouTube source: Home, Explore, Subscriptions, Library, Search, channel and playlist pages,
      Shorts, comments, native video player (quality, captions, speed, Picture in Picture),
      account actions, `spool://` and pasted links
- [x] Search with recent searches (your YouTube Music search history when signed in), suggestions, kind segments and paginated filtered results
- [x] Now Playing in the Apple Music layout (artwork tint, scrubber, volume, lyrics, AirPlay)
- [x] Queue: jump, remove, reorder, play next, add to queue
- [x] Like, add to library, follow, share
- [x] Create / rename / delete playlists, add songs or whole covers to a playlist
- [x] Recovery after web content termination, network changes and stuck streams; session restore
- [x] Audio quality, content language, haptics, ad skipping (on by default)
- [x] English and French
- [x] Synced lyrics: highlighted line follows playback, tap a line to seek (YouTube Music, LRCLib
      fallback)
- [x] Player health screen (*Settings → Diagnostics*): shows which page parts still respond,
      probed after every track change; new failures are logged
- [x] "See all" on Home, mood and artist shelves
- [x] "Start radio" from the menu of a song (shelves, track rows, Now Playing)
- [x] History grouped by period (Today, Yesterday, This week…) as a track list
- [x] Bad network: no reload while offline (resume when the network is back), low quality after
      an underrun or in Low Data Mode, buffer-ahead readout in the log and health screen
- [x] Play without a page load when YouTube Music's router is gone (`yt-navigate` fallback)
- [x] Play after a media error (device locked while paused) reloads the track at its position
- [x] New releases from followed artists, most played first (from the YouTube Music history):
      "New from your artists" shelf on Home, one local notification at 8:00 (on by default,
      *Settings → New releases*); background refresh from 7:00 plus a catch-up when the app
      opens, no server
- [x] Artist mixes (*Home → My Mixes*): pick artists, the app creates a private YouTube Music
      playlist of their songs, shuffled and interleaved; settings live in the playlist
      description so mixes sync across devices; *Regenerate* swaps in a new pick. Options:
      25 / 50 songs, similar artists, skip recently played, discoveries (30 % lesser-known
      songs)
- [x] Describe a Mix (*Home → My Mixes → New Mix → Describe*, iOS and macOS): a sentence becomes a list
      of songs. The on-device model (Foundation Models, one guided-generation call) writes up to
      4 YouTube Music playlist searches (song languages and mood first), whether to skip
      recently played songs, and a name; the sentence alone decides whether the mix is long. The app reads the tracks of the matching
      featured and community playlists and picks 25 songs (50 for a long mix): the named artists'
      share first, an even share per language, few songs from artists you already play, a new
      pick on every run. Remove songs, then *Save* or *Create and Play*; the mix is a private
      playlist with the sentence stored in its description, so *Regenerate* and *Edit Mix…* work
      on every device with Apple Intelligence. The *Describe* segment is hidden on devices without
      Apple Intelligence and shows a message when it is off or still downloading. Sentences in
      languages the model does not support (Hebrew) get a message before the model is called
- [x] Listening recap (*Collections → Recap*): week / month / year with minutes, plays, top
      artists and songs, hours of the day, new artists, change from the period before, and a
      shareable card. Plays are recorded on the device (one counts after 30 s, half the song
      when shorter; paused time and ads do not count); no backfill. Optional sync through a
      file in an iCloud Drive folder picked in *Settings → Listening recap* (merged by play,
      no CloudKit)
- [x] Siri and Shortcuts (App Intents, no entitlement needed): *Play Playlist* (with shuffle),
      *Search and Play*, *Start Radio*, *Like This Song*, with phrases in English and French.
      Starting playback opens the app (the web player needs its window); liking does not
- [x] Recognise the music around me: a Shortcut chains *Recognise Music* (Shazam) and *Search and
      Play*. In-app ShazamKit would need a paid developer account
- [x] Wake up to music: a Shortcuts automation on the Clock alarm runs *Play Playlist*. Unlocks
      first if the phone is locked
- [x] Visual Intelligence (Apple Intelligence iPhones): results for the text read on a cover or
      poster; tapping one opens or plays it. An image without text finds nothing
- [x] Distribution: every release includes an unsigned iOS `.ipa`, with a README guide to install it without Xcode (Sideloadly, AltStore, SideStore)
- [x] Distribution: the Mac app is signed with a Developer ID and notarized by Apple (falls back to ad-hoc when the signing secrets are not set)
- [x] Podcasts (iOS and macOS): a Podcasts page (*Discover → Podcasts*, sidebar on the Mac)
      with saved shows, then YouTube Music's podcasts page or, where the account does not have
      it (404, `/podcasts` redirects to Home), the podcast shelves of Home and Explore; show
      pages with save to library and paginated episodes (date, duration, progress), podcast and
      episode search filters, artist podcasts, saved shows in the Library
- [x] Author links (iOS and macOS): the subtitle of every cover and result opens its artist,
      playlist owner, podcast channel or show (a mix offers each artist); the player opens the
      show of a podcast episode instead of searching its name
- [x] My stats on artist pages (iOS and macOS): plays, minutes, first play and most played song
      from the listening recap's play log; new plays record the artist ids, older ones match by name
- [x] macOS menu bar player: now playing, seek, transport, volume, the next five entries and a
      way back to the main window, from an icon in the menu bar (Settings → General)
- [ ] **Verify on device** (code shipped, not yet measured):
  - Siri phrases, the Shortcuts actions, the *Recognise Music* and alarm automations, and
    Visual Intelligence results: none could run in the simulator
  - Longer buffer (*Settings → Bad network*, relaunch): do the `[buffer] … ahead=` log lines
    go well past ~25-35 s? If not, YouTube's `enable_server_driven_readahead` probably caps it
  - `yt-navigate` fallback: a play from the app logs `yt-navigate watch …` with no page load
    after it
  - Locking while paused, then play: the track comes back at its position
  - New releases: the morning background refresh logs `[releases] background: checked …`
    (iOS picks the time, from 7:00); the notification shows at 8:00
- [ ] **Direct queue reorder**: the page's queue object has no move method (`removeItem`,
      `shuffle`, `selectQueueItem` and an internal `store.dispatch` only); would need the
      internal action name, so on hold
- [ ] **Measured soak tests**: 60 min locked run with battery delta; phone call, AirPods
      disconnect and network handover recovery

## Music features

- [ ] **On this day**: what I was playing a month / a year ago, one tap to play it again
      (recap data; useful after a few months)
- [ ] **New releases ranked by my own play counts**: today the order comes from the YouTube Music
      history page (recent plays only); the recap's play log would give a longer view
- [ ] ~~Find a song by its lyrics~~ postponed: LRCLib's /api/search matches title, artist and
      album only, not lyrics; YouTube Music's own song search often finds a song from a lyric line
- [ ] **Music for a set duration**: "45 min" builds a queue that fits the trip or the workout
- [ ] ~~Offline / download of liked songs~~ not feasible: playback goes through the web player

## macOS

- [ ] **Menu bar player, next steps**: a Like button in the panel, an icon that changes while
      playing, and media errors mirrored into `PlaybackState`

## iOS integration

- [ ] **Widgets**: now-playing widget with play/pause (App Group + App Intents)
- [ ] **CarPlay**: blocked by Apple's `carplay-audio` entitlement (not available to sideloaded
      builds); the system *Now Playing* screen already works
- [ ] **In-app alarm** (AlarmKit, iOS 26): an alarm whose button opens the app and starts a
      playlist, as an alternative to the Shortcuts automation
- [ ] **Spotlight**: index my playlists, albums and liked songs (Core Spotlight) so they can be
      found and played from the iPhone search
- [ ] **iPad layout**: sidebar and two-column detail screens

## Apple Intelligence

On-device, free, no server. Needs an Apple Intelligence iPhone (15 Pro or later) with Apple
Intelligence on; the features hide themselves otherwise. The on-device model does not
understand Hebrew: sentences must be in a supported language (English, French...).

- [ ] **Playlist name and description** suggested from the tracks it contains
- [ ] **Generated playlist covers** (Image Playground) from the playlist name or mood

## Quality

- [ ] **UI tests**: Home → play → Now Playing flow against a fake client
- [ ] **Accessibility pass**: full VoiceOver audit, largest Dynamic Type on detail and Now Playing
- [ ] **More languages**: Spanish, German, Hebrew (RTL layout check)

## YouTube next

- [ ] **Share extension**: "Open in Spool" from the share sheet of Safari, Messages or the YouTube app
- [ ] **Automatic Picture in Picture** on iPhone when leaving the app during a video
- [ ] **Channel notifications** (all, personalized, none) from the Subscribe button
- [ ] **"Latest" heading** above the first videos of the Subscriptions feed

## Out of scope for now

- Scrobbling (Last.fm, ListenBrainz)
- Equalizer
- Live Activity: the system Now Playing card already covers the lock screen and Dynamic Island
