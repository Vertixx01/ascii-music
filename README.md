<p align="center"><img src="docs/logo.png" alt="The ascii-music logo: a pair of notes drawn in characters" width="128" /></p>

# ascii-music

<p align="center">
  <a href="https://github.com/Vertixx01/ascii-music/releases/latest"><img src="https://img.shields.io/github/v/release/Vertixx01/ascii-music?label=download" alt="Latest release" /></a>
  <a href="https://github.com/Vertixx01/ascii-music/releases"><img src="https://img.shields.io/github/downloads/Vertixx01/ascii-music/total" alt="Downloads" /></a>
  <a href="https://github.com/Vertixx01/ascii-music/actions/workflows/ci.yml"><img src="https://github.com/Vertixx01/ascii-music/actions/workflows/ci.yml/badge.svg" alt="Build status" /></a>
  <a href="https://github.com/Vertixx01/ascii-music/stargazers"><img src="https://img.shields.io/github/stars/Vertixx01/ascii-music" alt="Stars" /></a>
</p>

A music player that looks like a terminal. It draws each song's cover art as coloured letters, and the letters move with the music.

![The player showing a cover as ASCII art, with the track title, two lines of lyrics and the transport bar](docs/screenshots/main.png)

It plays local files, keeps a queue, shows synced lyrics, and can search for a song online and fetch it. Everything works from the keyboard.

<p align="center">
  <img src="docs/screenshots/demo.gif" alt="The ASCII cover pulsing in time with the music" width="400" />
</p>

## A look around

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/cinema.png" alt="Cinema view" /><br /><b>Cinema view</b> (<kbd>k</kbd>): the cover on the left, large lyrics on the right, over the cover's own colours.</td>
    <td width="50%"><img src="docs/screenshots/hazy.png" alt="Hazy window style with the queue open" /><br /><b>Hazy window style</b> (<kbd>w</kbd>) with the queue open (<kbd>l</kbd>). The default style is the solid terminal look above.</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/lyrics.png" alt="Lyrics view" /><br /><b>Lyrics view</b> (<kbd>y</kbd>): the whole song, the current line lit and filled in word by word.</td>
    <td><img src="docs/screenshots/library.png" alt="Library view" /><br /><b>Library</b> (<kbd>j</kbd>): the albums in your music folder, each cover a small ASCII picture.</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/equalizer.png" alt="Equalizer" /><br /><b>Equalizer</b> (<kbd>q</kbd>): eight bands drawn as text bars, with presets.</td>
    <td><img src="docs/screenshots/settings.png" alt="Settings panel" /><br /><b>Settings</b> (<kbd>,</kbd>): every option in one list.</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/playlists.png" alt="Playlists" /><br /><b>Playlists</b> (<kbd>u</kbd>): save the queue under a name, import and export <code>.m3u</code>.</td>
    <td><img src="docs/screenshots/setup.png" alt="Setup guide" /><br /><b>Setup guide</b>: shown on first launch, and any time from the menu.</td>
  </tr>
</table>

Nine visual modes decide how the letters react (<kbd>v</kbd>). Four of them, left to right: spectrum, rain, shock, ripple.

![Four visual modes side by side](docs/screenshots/visuals.png)

The covers, track names and lyrics in these pictures were generated for the screenshots.

## Features

- **Audio-reactive ASCII art** from the track's embedded cover, or a `cover.jpg` in its folder. Twelve visual modes, including matrix, a slow drift for quiet music, and auto, which picks one to suit the music and changes on the beat. The art follows the track's tempo, and can be drawn in letters or in braille dots for finer detail. Adjustable glyph size and effect strength.
- **Themes & Plugins**: five built-in themes, more from the [theme marketplace](#themes), plus declarative [plugins](#plugins) (including in-app Spotify account login for viewing and downloading your private playlists and Liked Songs without developer keys).
- **Local playback** of MP3, FLAC, M4A, AAC, OGG, Opus and WAV. Open files or folders, drop them on the window, or set a music folder that loads on every start.
- **Queue** with cover thumbnails, filter-as-you-type, drag to reorder, shuffle and repeat. The queue and your place in the track come back on the next launch.
- **Lyrics**, synced by line or by word, from embedded tags or a `.lrc` or `.ttml` file with the same name as the track.
- **Views**: lyrics, cinema, ambient (the art alone, edge to edge) and a small always-on-top mini mode.
- **Online search**: type a song, or paste a Spotify or YouTube link, and the track is fetched as a tagged MP3 with cover and lyrics. The two programs this needs are installed for you.
- **Library**: browse the music folder by artist and album.
- **Playlists**: save and load named queues, import and export `.m3u`, or paste a public Spotify playlist link to fetch the whole list into its own folder.
- **Equalizer**: eight bands, presets for flat, bass boost, vocal, treble and loudness.
- **Crossfade** between tracks, or **gapless** playback when crossfade is off, and a **sleep timer** that fades out after a set time or at the end of the track.
- **Volume levelling** evens out loud and quiet tracks, per track or per album. It uses ReplayGain tags when a file has them, and otherwise measures the file once with ffmpeg.
- **Media keys and system controls**: the Windows media overlay, MPRIS on Linux, and the lock screen and notification on macOS, Android and iOS show the track and control playback.
- **Listening history**: play counts feed smart playlists (most played, recently added, never played, not heard in a while) and a monthly recap card ("month recap card…" in the menu), a picture of your month to save or share.
- **Discord and scrobbling**, both off until you set them up: show what you're playing on Discord, and scrobble to Last.fm or ListenBrainz (see [Connections](#connections)).
- **Export**: save the art as a PNG, copy it as text, or record a few seconds of it as a WebM or GIF.
- **Updates**: the app can check for a new version on launch and point you to it. You can turn the check off.
- **Every platform**: Windows, macOS and Linux, plus Android and iOS (see [Platforms](#platforms)).

## Download

Get the build for your system from the [latest release](https://github.com/Vertixx01/ascii-music/releases/latest): an installer (`ascii-music-Setup-<version>.exe`) or a `.zip` for Windows, a `.zip` with the app for macOS, a `.tar.gz` for Linux and an `.apk` for Android. Unzip and run `ascii_music`. The Windows and macOS builds are not code-signed, so the system warns you the first time you open them.

## Run from source

The app is written in [Flutter](https://flutter.dev) (3.38 or newer).

```sh
flutter pub get
flutter run -d windows        # or macos, linux, or a connected phone
```

To open files straight away, pass them along: `flutter run -d windows --dart-entrypoint-args path/to/song.mp3`. A built app takes them as ordinary arguments, so "Open with" works too.

On Linux, Flutter needs `clang cmake ninja-build pkg-config libgtk-3-dev libasound2-dev libwebkit2gtk-4.1-dev libsoup-3.0-dev` to build.

### For online search

Online search runs two programs:

- [yt-dlp](https://github.com/yt-dlp/yt-dlp) fetches the audio.
- [ffmpeg](https://ffmpeg.org) writes the tags and cover. It also records clips of the art, and decodes the few formats the audio engine cannot (M4A and AAC).

If they are already on your `PATH`, the app uses those. If not, it downloads them itself on first launch (or the first time you search) into its own data folder, and uses them from there; nothing is added to your `PATH`. The files come from the official yt-dlp release and the yt-dlp project's ffmpeg builds on GitHub, and each download is checked against its published SHA-256 checksum before it is used. The setup guide shows whether both were found, and settings, online search, "yt-dlp and ffmpeg" installs what is missing or refreshes the app's own yt-dlp.

On macOS only yt-dlp can be installed this way; get ffmpeg with `brew install ffmpeg`. Everything else in the app works without either program.

### Platforms

Everything works on Windows, macOS and Linux. On Android and iOS the player, art, lyrics, library, playlists, equalizer and online search work, with the screen's buttons standing in for the keyboard; but phones cannot run yt-dlp or ffmpeg, so fetching tracks, recording clips and playing M4A/AAC files are desktop-only. Mini mode and always on top are desktop-only too. There is no web build: a browser cannot read your music folder or run the online search.

## Shortcuts

Press <kbd>?</kbd> in the app for this list, or <kbd>tab</kbd> for the menu.

| Key | What it does |
| --- | --- |
| <kbd>space</kbd> | Play or pause |
| <kbd>←</kbd> <kbd>→</kbd> | Seek 5 seconds |
| <kbd>↑</kbd> <kbd>↓</kbd> or scroll | Volume |
| <kbd>n</kbd> <kbd>p</kbd> | Next, previous track |
| <kbd>s</kbd> / <kbd>r</kbd> | Shuffle / repeat (off, all, one) |
| <kbd>m</kbd> | Mute |
| <kbd>q</kbd> | Equalizer |
| <kbd>z</kbd> | Sleep timer: 15, 30, 45, 60 minutes, end of track |
| <kbd>o</kbd> / <kbd>f</kbd> | Open files / open a folder |
| <kbd>d</kbd> | Search online |
| <kbd>j</kbd> | Library |
| <kbd>u</kbd> | Playlists |
| <kbd>l</kbd> | Queue. Inside it: <kbd>/</kbd> filter, <kbd>enter</kbd> play, <kbd>del</kbd> remove, <kbd>shift</kbd>+<kbd>↑</kbd><kbd>↓</kbd> move |
| <kbd>y</kbd> | Lyrics view |
| <kbd>k</kbd> | Cinema view |
| <kbd>b</kbd> | Ambient mode |
| <kbd>i</kbd> | Mini mode (or double-click the art) |
| <kbd>v</kbd> / <kbd>t</kbd> | Visual mode / colour theme |
| <kbd>shift</kbd>+<kbd>t</kbd> | Themes: installed ones and the marketplace |
| <kbd>shift</kbd>+<kbd>p</kbd> | Plugins: installed ones and the plugin marketplace |
| <kbd>w</kbd> | Window style: terminal, hazy |
| <kbd>+</kbd> <kbd>-</kbd> | Glyph size |
| <kbd>x</kbd> / <kbd>g</kbd> | Effect strength / background glow |
| <kbd>h</kbd> | Show or hide track info over the art |
| <kbd>a</kbd> | Always on top |
| <kbd>e</kbd> / <kbd>c</kbd> | Save the art as a PNG / copy it as text |
| <kbd>.</kbd> | Record a clip of the art (press again to stop early) |
| <kbd>,</kbd> | Settings |

The keyboard's media keys (play/pause, next, previous) work while the window has focus.

## Lyrics

The player looks for lyrics in this order:

1. A `.ttml` file with the track's name, next to it or in a `lyrics` folder beside it (word-by-word timing).
2. A `.lrc` file in the same places (line timing, or word timing in the enhanced format).
3. Lyrics embedded in the file's tags.
4. If you turn it on, [lrclib.net](https://lrclib.net).

The online lookup is **off by default**. When it is on and a track has no lyrics, the app sends that track's title, artist, album and length to lrclib.net and caches the answer on disk. Turn it on under settings, lyrics, "find online".

## Online search

Press <kbd>d</kbd> and type a song and artist, or paste a link:

- Typed text searches YouTube Music for songs.
- A Spotify track, album or playlist link lists its tracks. Each is matched to the same recording on YouTube Music by title, artist, album and length.
- A YouTube link gives that video.

<kbd>enter</kbd> fetches the selected track into your download folder and plays it. <kbd>shift</kbd>+<kbd>enter</kbd> fetches the whole list. For a Spotify playlist or album, the tracks go into a folder named after it, as described below. Lyrics, when the service has them, are saved as `.lrc` in a `lyrics` folder inside the download folder.

### A whole Spotify playlist

Paste the link of a public playlist or album into online search (<kbd>d</kbd>) and press <kbd>shift</kbd>+<kbd>enter</kbd>, or open playlists (<kbd>u</kbd>), press <kbd>a</kbd> and paste it there. The app reads the track list, fetches 4 tracks at a time (1 to 8, under settings, online search, "playlist downloads at once"), and saves the result as a playlist under the list's name. The tracks go into a folder of that name inside your download folder, together with their lyrics and an `.m3u` file other players can open. A bar at the top right shows how far it has got, so you can close the box and keep listening while it works. Its × stops the download after the tracks in flight and keeps what is already there; adding the same link again skips the tracks it already has. Private playlists cannot be read.

What leaves your computer: the text or link you typed goes to YouTube Music or Spotify's public pages, and yt-dlp downloads the audio from YouTube. No account or key is used. Only fetch music you have the right to download; that part is on you.

## Recording a clip

<kbd>.</kbd> records the art for 10 seconds (5 to 30, under settings), together with the music that is playing, and then asks where to save it. The clip is a WebM video. Name it `.gif` in the save dialog to get a GIF instead; a GIF has no sound and is scaled down so it stays small enough to share. Recording uses ffmpeg, so it is desktop-only.

## Themes

<kbd>shift</kbd>+<kbd>t</kbd> opens the themes box. "installed" lists the five built-in themes and any you added; <kbd>enter</kbd> switches to one. <kbd>tab</kbd> goes to "browse", the marketplace: themes other people published on GitHub. <kbd>i</kbd> installs one, <kbd>u</kbd> updates it when a newer version is out, <kbd>del</kbd> removes it and <kbd>o</kbd> imports a theme file from your computer.

A theme is a small JSON file of colours, characters and a border style. It cannot run code. The app checks every theme before using it, and refuses one whose text would be hard to read. Browsing only contacts GitHub, and the first time you open it the app says exactly what it fetches. To make and publish your own, see [docs/themes.md](docs/themes.md).

## Plugins

<kbd>shift</kbd>+<kbd>p</kbd> opens the plugins marketplace. Install **Spotify Library** to sign into your own Spotify account via an in-app browser and browse or download your private playlists, Liked Songs, and saved albums without creating any developer keys. Plugins are declarative JSON manifests (`ascii-music-plugin.json`); see [docs/plugins.md](docs/plugins.md).

## Connections

"connections…" in the menu sets up three optional services. All are off until you fill them in. Each sends only the title, artist and album of what you play, and the time.

- **Discord**: make an application at [discord.com/developers](https://discord.com/developers/applications), paste its Application ID, and turn the status on. Your profile then shows "Listening to" with the track and the time. It goes through the Discord app running on your computer, so it works only while Discord is open.
- **ListenBrainz**: paste your user token from [listenbrainz.org/settings](https://listenbrainz.org/settings/). The app checks it straight away.
- **Last.fm**: create an API account at [last.fm/api/account/create](https://www.last.fm/api/account/create), paste its key and shared secret, then choose "sign in" and allow ascii-music in the browser page that opens.

A track is scrobbled once you've heard half of it or four minutes, whichever comes first, as both services ask. Tracks shorter than 30 seconds and tracks without an artist are skipped. Scrobbles made offline wait in `scrobbles.json` and are sent with the next one. API keys and tokens are kept in `credentials.json` inside the app data folder (isolated from ordinary settings, `0600` on POSIX), and a settings reset keeps them.

## Updates and about

The app asks GitHub's release page for a newer version each time it starts. When one is out it says so, and "check now" (or <kbd>o</kbd> in the about box) opens the release page to download it. The check sends nothing but an ordinary request to GitHub. Turn it off under settings, updates, "check on launch".

"about…" in the menu shows the version, who made it and where the update check stands.

## Building

```sh
flutter build windows     # on Windows: build/windows/x64/runner/Release
flutter build macos       # on a Mac:   build/macos/Build/Products/Release
flutter build linux       # on Linux:   build/linux/x64/release/bundle
flutter build apk         # Android:    build/app/outputs/flutter-apk
flutter build ios         # on a Mac, with Xcode and a signing team
```

For the Windows installer, build the app and then run [Inno Setup](https://jrsoftware.org/isinfo.php) on `installer/windows.iss`; it writes `dist/ascii-music-Setup-<version>.exe`.

Two workflows live in `.github/workflows`:

- **ci.yml** analyzes the code, runs `flutter test`, and builds for Windows, Linux and Android on every push and pull request.
- **release.yml** runs when you push a tag like `v1.0.1`. It builds Windows, macOS, Linux and Android and attaches them to a GitHub release for that tag. The tag must match `version` in `pubspec.yaml` and `appVersion` in `lib/services/files.dart`, since that is the number the app compares.

## Project layout

```
lib/
  main.dart        starts the window, the audio engine and the app
  app/
    controller.dart  ties everything together: queue, playback, keys, menus
    window.dart      window size, mini mode, always on top
  art/             turns a cover into the moving ASCII art (glyph atlas, visual modes, recap card)
  audio/           two audio decks, equalizer, crossfade and gapless, the spectrum and tempo the art follows
  core/            settings, session and playlists; lyrics parsing; play stats; the theme format; shared types
  services/        files, tags and library scan; online search and fetching; yt-dlp and ffmpeg;
                   recording; update check; file dialogs; loudness; media controls; Discord;
                   scrobbling; the theme marketplace
  ui/              the screen, the bar, the queue, the lyrics view, and the panels in ui/panels/
docs/themes.md   how to make and publish a theme
docs/plugins.md  how marketplace plugins and Spotify login work
marketplace/     featured themes, featured plugins, blocklist and examples
assets/fonts/    Cascadia Mono (SIL Open Font License, see OFL.txt)
assets/icon/     the app icon (icon.svg is the source, icon.png the raster all platform icons are made from)
```

## Credits

- Tags and covers are read with [audio_metadata_reader](https://pub.dev/packages/audio_metadata_reader); audio plays through [flutter_soloud](https://pub.dev/packages/flutter_soloud).
- The online search follows the approach of [Echolite](https://github.com/WilliamSchack/Echolite): find the track on Spotify's public page, match it on YouTube Music, fetch with yt-dlp. The code here is written from scratch.
- The lyrics and cinema views take their cues from the Spicy Lyrics and Beautiful Lyrics extensions for Spicetify, and the hazy window style from the Hazy theme.
