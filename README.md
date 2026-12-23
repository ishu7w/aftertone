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
    <td width="50%"><img src=".github/assets/lyrics.png" alt="Synchronized lyrics lighting up word by word over a liquid glass album cover"></td>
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
| **Island** | See each new song's name, then expand the player at the top of the screen to seek, change tracks, set volume, shuffle or repeat and switch audio output. Choose a classic or floating layout. |
| **Lyrics** | Follow synchronized lyrics in five styles, import a timed `.lrc` file or adjust timing for every song or just one. |
| **Desktop** | Display album art as a spinning record, a sleeve or a wash of color behind your windows. |
| **Beat Glow** | Choose where the light appears, light kicks and snares in the two strongest colors from the album cover, or keep the light steady. |
| **Sound** | Adjust five EQ bands or choose a preset. Apple Music uses its own equalizer. Spotify processing is experimental and opt-in. |
| **Utilities** | Start a timer, jot down a note or open the calendar, weather and camera mirror from the Island. |

## Build and run

Use **macOS 14 or later** and a recent version of Xcode Command Line Tools. If the tools are missing, run `xcode-select --install` and finish the installation first.

```sh
git clone https://github.com/ishu7w/aftertone.git
cd aftertone
./scripts/build.sh
open .build/Aftertone.app
```

The script builds for your Mac and signs the app locally. There are no third-party packages to install. This project is distributed as source. Locally packaged ZIPs do not carry an Apple notarization ticket.

### Upgrading from 0.4

Quit the old app before launching 0.5. Settings, notes and imported lyrics stay in place. The main window opens once after the upgrade, then stays closed until you open it from the menu bar.

### Upgrading from 0.3

Quit the old app before launching the new one. Aftertone copies preferences on first launch and still reads older lyric files. Because the app identifier changed, macOS may ask for permissions again. If you used Open at Login, remove the old login item and enable the new one.

## First play

1. Start a song in the Spotify or Music desktop app.
2. Click the disc icon in the menu bar, choose **Connect Spotify or Music** and allow Automation when macOS asks.
3. Click the compact Island or choose **Toggle Island**. Right-click the song title to copy the title and artist.
4. For lyrics, open **Aftertone → Lyrics**. Choose **Fetch synchronized lyrics** for online lookup or **Import Timed Lyrics** for a local UTF-8 file. You can also drop one UTF-8 `.lrc` file onto the drop area in Lyrics. Imported lyrics take priority.

If the player is empty, check **System Settings → Privacy & Security → Automation** and make sure playback is on this Mac. Spotify Connect devices can differ in seeking and playback controls.

## Customize your player

- **Island** — Choose Album for a tint from the current cover. Adjust Extra width or choose a floating layout.
- **General → Player display** — Select the screen for the Island, desktop scene and new previews. Automatic selection takes over while that display is disconnected.
- **Lyrics → Background** — Choose Cover to see the album cover through moving liquid glass, or pick Black, White or Aura.
- **Lyrics → This song only** — Move lyrics earlier or later for the current song. The same control appears in the full-screen view.
- **General → Low Power Mode** — Slow down playback checks, lyric animations and the playback bars.
- **General → Export Settings** — Save styles and layout as JSON. Importing applies the file’s settings immediately. Personal notes, playback permissions and shortcuts stay on the current Mac.

Enable **Global playback shortcuts** in General to use these controls while another app has focus.

| Keys | Action |
| --- | --- |
| ⌃ ⌥ ⌘ ← | Previous |
| ⌃ ⌥ ⌘ Space | Play or pause |
| ⌃ ⌥ ⌘ → | Next |

### Compatibility and privacy

- Beat-reactive lighting and Spotify EQ require macOS 14.2 or later and system audio access.
- The lock-screen preview runs inside Aftertone. macOS can hide the actual overlay behind its login screen.
- Browser video controls are optional and require JavaScript from Apple Events in Safari or Chrome.
- Read [Data and permissions](PRIVACY.md) for details about network requests, local storage and optional camera, location, calendar and keyboard access.

## Development

See [Contributing](CONTRIBUTING.md) for the local workflow and pull request checklist.

| Command | Result |
| --- | --- |
| `bash scripts/check-media.sh` | Test media, lyric timing, song name matching, beat detection, the flash limit, album colors, settings migration and Island layout. |
| `./scripts/build.sh --debug` | Build an unoptimized app for debugging. |
| `./scripts/build.sh --universal` | Build for Apple silicon and Intel in `.build/universal/`. |
| `bash scripts/package.sh --local` | Run tests, verify both architectures and package a local ZIP with a checksum and separate debug symbols. |

GitHub Actions runs the local packaging checks on pushes and pull requests. The universal build includes Intel code. Runtime testing so far has been on Apple silicon.

The website is in `site/`. Open `site/index.html` in a browser; there is nothing to build or install. Its download button expects a packaged app at `site/download/Aftertone-0.5.0.zip`, which is not kept in the repository.

For bug reports, include your macOS version, Mac architecture, active player and steps to reproduce. Omit personal media, notes and account information.

## Credits and license

Aftertone is an independent project inspired by Needle. It includes no Needle binaries or artwork. Spotify and Apple Music are trademarks of their respective owners.

[LRCLIB](https://lrclib.net/docs) provides optional lyric lookup. Weather data comes from [Open-Meteo](https://open-meteo.com/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Aftertone selects and formats forecast fields for the Island. The free weather endpoint is for [noncommercial use](https://open-meteo.com/en/terms).

Aftertone’s source code is available under the [MIT License](LICENSE). Third-party content and services retain their own terms.
