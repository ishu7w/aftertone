<p align="center">
  <img src=".github/assets/aftertone.png" width="112" alt="">
</p>
<h1 align="center">Aftertone</h1>
<p align="center">Control Spotify and Apple Music from your Mac’s notch.<br>Follow the lyrics, put a record on your desktop, or light up the screen to the beat.</p>
<p align="center">
  <a href="https://github.com/ishu7w/aftertone/actions/workflows/macos.yml"><img alt="macOS build and tests" src="https://github.com/ishu7w/aftertone/actions/workflows/macos.yml/badge.svg?branch=main"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-34343a">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-f48463"></a>
</p>
<p align="center">
  <a href="#build-and-run">Build and run</a> ·
  <a href="#first-play">First play</a> ·
  <a href="PRIVACY.md">Privacy</a> ·
  <a href="https://github.com/ishu7w/aftertone/issues">Report an issue</a>
</p>

<p align="center">
  <img src=".github/assets/beat-glow.png" width="600" alt="Aftertone’s Beat Glow settings showing Rim, Edges, Corners and Sides lighting styles">
</p>

Aftertone is a native SwiftUI and AppKit menu bar app. It works alongside the music apps you already use. No Aftertone account is required.

| Feature | What you can do |
| --- | --- |
| **Island** | Expand the player at the top of the screen to seek, change tracks or switch audio output. Choose a classic or floating layout. |
| **Lyrics** | Follow synchronized lyrics in five styles, import a timed `.lrc` file or adjust timing by up to two seconds. |
| **Desktop** | Display album art as a spinning record, a sleeve or a wash of color behind your windows. |
| **Beat Glow** | Choose where the light appears, sample colors from the album cover and switch between steady and beat-reactive lighting. |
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

## First play

1. Start a song in the Spotify or Music desktop app.
2. Click the disc icon in the menu bar, choose **Connect Spotify or Music** and allow Automation when macOS asks.
3. Click the compact Island or choose **Toggle Island**. Right-click the song title to copy the title and artist.
4. For lyrics, open **Aftertone → Lyrics**. Choose **Fetch synchronized lyrics** for online lookup or **Import Timed Lyrics** for a local UTF-8 file. Imported lyrics take priority.

If the player is empty, check **System Settings → Privacy & Security → Automation** and make sure playback is on this Mac. Spotify Connect devices can differ in seeking and playback controls.

### Compatibility and privacy

- Beat-reactive lighting and Spotify EQ require macOS 14.2 or later and system audio access.
- The lock-screen preview runs inside Aftertone. macOS can hide the actual overlay behind its login screen.
- Browser video controls are optional and require JavaScript from Apple Events in Safari or Chrome.
- Read [Data and permissions](PRIVACY.md) for details about network requests, local storage and optional camera, location, calendar and keyboard access.

## Development

| Command | Result |
| --- | --- |
| `bash scripts/check-media.sh` | Run offline tests for lyric matching, caching, seeks, browser timing and audio processing. |
| `./scripts/build.sh --debug` | Build an unoptimized app for debugging. |
| `./scripts/build.sh --universal` | Build for Apple silicon and Intel in `.build/universal/`. |
| `bash scripts/package.sh --local` | Run tests, verify both architectures and package a local ZIP with a checksum and separate debug symbols. |

GitHub Actions runs the local packaging checks on pushes and pull requests. The universal build includes Intel code. Runtime testing so far has been on Apple silicon.

For bug reports, include your macOS version, Mac architecture, active player and steps to reproduce. Omit personal media, notes and account information.

## Credits and license

Aftertone is an independent project inspired by Needle. It includes no Needle binaries or artwork. Spotify and Apple Music are trademarks of their respective owners.

[LRCLIB](https://lrclib.net/docs) provides optional lyric lookup. Weather data comes from [Open-Meteo](https://open-meteo.com/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Aftertone selects and formats forecast fields for the Island. The free weather endpoint is for [noncommercial use](https://open-meteo.com/en/terms).

Aftertone’s source code is available under the [MIT License](LICENSE). Third-party content and services retain their own terms.
