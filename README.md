<h1 align="center">Aftertone</h1>
<p align="center">
  <img src=".github/assets/social.png" width="100%" alt="Aftertone’s expanded Island with album artwork, a playback timeline, shuffle, repeat and volume">
</p>
<p align="center">
  <a href="https://github.com/ishu7w/aftertone/actions/workflows/macos.yml"><img alt="macOS build and tests" src="https://github.com/ishu7w/aftertone/actions/workflows/macos.yml/badge.svg?branch=main"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-34343a">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-f48463"></a>
</p>
<p align="center">
  <a href="#build-and-run">Build and run</a> ·
  <a href="#first-play">First play</a> ·
  <a href="CHANGELOG.md">What’s new</a> ·
  <a href="PRIVACY.md">Privacy</a> ·
  <a href="https://github.com/ishu7w/aftertone/issues">Report an issue</a>
</p>

Aftertone is a native SwiftUI and AppKit menu bar player for **Spotify and Apple Music**. Click the Island at the top of your screen to control playback, open lyrics or switch speakers. It works on Macs with and without a notch.

<table>
  <tr>
    <td width="50%"><picture><source media="(prefers-reduced-motion: reduce)" srcset=".github/assets/island.png"><img src=".github/assets/island.gif" alt="The compact Island expanding into playback controls"></picture></td>
    <td width="50%"><img src=".github/assets/lyrics.png" alt="Synchronized lyrics lighting up word by word in front of soft light from the album cover"></td>
  </tr>
  <tr>
    <td><img src=".github/assets/player.png" alt="Now Playing with album colors and playback shortcuts"></td>
    <td><img src=".github/assets/beat-glow.png" alt="Beat Glow with four lighting styles"></td>
  </tr>
</table>

*Previews use fictional music and original artwork. The animation illustrates the Island transition.*

## Features

| Feature | What you can do |
| --- | --- |
| **Island** | See each new song's name under the notch, and the line being sung if you like. Swipe with two fingers to change the song, or open the player to seek, set volume, shuffle or repeat and switch audio output. Choose a classic or floating layout. |
| **Lyrics** | Follow synchronized lyrics in five styles, from calm lines to constellations that form word by word. Control the music from the full-screen view, import a timed `.lrc` file or adjust timing for every song or just one. |
| **Desktop and lock screen** | Display album art as a spinning record, a sleeve or a wash of color behind your windows, and a glass player card while the Mac is locked. |
| **Beat Glow** | Choose where the light appears, light kicks and snares in the two strongest colors from the album cover, or keep the light steady. |
| **Sound** | Adjust five EQ bands or choose a preset. Apple Music uses its own equalizer. Spotify processing is experimental and opt-in. |
| **Utilities** | Start a timer that counts down beside your music, jot down a note or open the calendar, weather and camera mirror from the Island. |

## Download

Get the disk image from the [Releases](https://github.com/ishu7w/aftertone/releases) page. It is built for Apple silicon and Intel Macs with **macOS 14 or later**.

1. Open the disk image and drag Aftertone into Applications.
2. Open Aftertone. It is not notarized by Apple, so macOS stops it the first time.
3. Open **System Settings → Privacy & Security**, scroll down and choose **Open Anyway**.

## Build and run

Use **macOS 14 or later** and a recent version of Xcode Command Line Tools. If the tools are missing, run `xcode-select --install` and finish the installation first.

```sh
git clone https://github.com/ishu7w/aftertone.git
cd aftertone
./scripts/build.sh
open .build/Aftertone.app
```

The script builds for your Mac and signs the app locally. There are no third-party packages to install.

### Upgrading from 0.4 or 0.5

Quit the old app before launching 0.6. Settings, notes and imported lyrics stay in place. After an upgrade from 0.4 the main window opens once, then stays closed until you open it from the menu bar.

After an update macOS asks again whether Aftertone may record system audio. Choose **Allow**, or Beat Glow cannot follow the music. You can change this later under **System Settings → Privacy & Security → Screen & System Audio Recording**.

### Upgrading from 0.3

Quit the old app before launching the new one. Aftertone copies preferences on first launch and still reads older lyric files. Because the app identifier changed, macOS may ask for permissions again. If you used Open at Login, remove the old login item and enable the new one.

## First play

1. Start a song in the Spotify or Music desktop app.
2. Click the Aftertone icon in the menu bar. If it shows no song, choose **Connect** and allow Automation when macOS asks.
3. Click the closed Island to open the player, or swipe over it with two fingers to change the song. Right-click the song title to copy the title and artist.
4. For lyrics, open **Settings → Lyrics**. Turn on **Find Lyrics Online**, or choose **Import Timed Lyrics** for a local UTF-8 `.lrc` file. You can also drop the file onto that row. Imported lyrics take priority.

If the player is empty, check **System Settings → Privacy & Security → Automation** and make sure playback is on this Mac. Spotify Connect devices can differ in seeking and playback controls.

## Customize your player

- **Island** — Choose Album for a tint from the current cover. Adjust Extra Width or choose a floating layout.
- **General → Display** — Select the screen for the Island, desktop scene and new previews. Automatic selection takes over while that display is disconnected.
- **Island → Lyrics in the Notch** — Show the line being sung under the notch. It is off until you turn it on here or in the menu bar menu.
- **Lyrics → Background** — Choose Cover for slow, soft light in the colors of the album cover, or pick Black, White or Aura.
- **Lyrics → This Song Only** — Move lyrics earlier or later for the current song. The same control appears in the full-screen view.
- **General → Low Power Mode** — Slow down playback checks, lyric animations and the playback bars. This is also on while macOS is in Low Power Mode.
- **General → Export Settings** — Save styles and layout as JSON. Importing applies the file’s settings immediately. Personal notes, playback permissions and shortcuts stay on the current Mac.

Turn on **Playback Shortcuts** in General to use these controls while another app has focus.

| Keys | Action |
| --- | --- |
| ⌃ ⌥ ⌘ ← | Previous |
| ⌃ ⌥ ⌘ Space | Play or pause |
| ⌃ ⌥ ⌘ → | Next |

These keys work in full-screen lyrics:

| Keys | Action |
| --- | --- |
| Space | Play or pause |
| ← and → | Back or ahead five seconds |
| ⌘ ← and ⌘ → | Previous or next song |
| S and B | Next style or background |
| − and + | Move the words later or earlier for this song |
| Esc | Close |

In Lines, click a line to jump to it.

### Compatibility and privacy

- Beat-reactive lighting and Spotify EQ require macOS 14.2 or later and system audio access.
- The lock-screen preview runs inside Aftertone. macOS can hide the actual overlay behind its login screen.
- Browser video controls are optional and require JavaScript from Apple Events in Safari or Chrome.
- Read [Data and permissions](PRIVACY.md) for details about network requests, local storage and optional camera, location, calendar and keyboard access.

## Development

See [Contributing](CONTRIBUTING.md) for the local workflow and pull request checklist.

| Command | Result |
| --- | --- |
| `bash scripts/check-media.sh` | Test media, lyric timing, constellations, song name matching, beat detection, the flash limit, album colors, settings migration and Island layout. |
| `./scripts/build.sh --debug` | Build an unoptimized app for debugging. |
| `./scripts/build.sh --universal` | Build for Apple silicon and Intel in `.build/universal/`. |
| `bash scripts/package.sh --local` | Run tests, verify both architectures and package a ZIP and a disk image with checksums and separate debug symbols. |

GitHub Actions runs the local packaging checks on pushes and pull requests. The universal build includes Intel code. Runtime testing so far has been on Apple silicon.

The website is in `site/`. Open `site/index.html` in a browser; there is nothing to build or install. Its download button expects a packaged app at `site/download/Aftertone-0.5.0.zip`, which is not kept in the repository.

For bug reports, include your macOS version, Mac architecture, active player and steps to reproduce. Omit personal media, notes and account information.

## Credits and license

Aftertone is an independent project inspired by Needle. It includes no Needle binaries or artwork. Spotify and Apple Music are trademarks of their respective owners.

[LRCLIB](https://lrclib.net/docs) provides optional lyric lookup. Weather data comes from [Open-Meteo](https://open-meteo.com/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Aftertone selects and formats forecast fields for the Island. The free weather endpoint is for [noncommercial use](https://open-meteo.com/en/terms).

Aftertone’s source code is available under the [MIT License](LICENSE). Third-party content and services retain their own terms.
