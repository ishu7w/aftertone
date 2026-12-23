# Aftertone data and permissions

Aftertone has no account or built-in analytics service. Features use macOS permissions. You can turn features off in Aftertone and review access in System Settings → Privacy & Security.

| Feature | Data and destination |
| --- | --- |
| Playback | Automation reads playback details, volume, shuffle and repeat, and sends controls to running players. Aftertone also listens for the change notices that Spotify and Music post on this Mac, and uses them only as a cue to read the player. Spotify artwork is downloaded from scdn.co or its subdomains. Music supplies artwork locally. |
| Synchronized lyrics | Enabling retrieval, including through lock-screen lyrics, sends song title, artist, album and duration to LRCLIB. Two lookups with the same details are sent at the same time, and more follow if neither finds the song. A failed lookup is sent again up to four times during the same song. Imported timed lyrics take priority. Browser video titles are excluded from this lookup. |
| Browser controls | Optional JavaScript via Apple Events reads the selected tab’s video timing, title, artist and a locally computed identifier in Safari or Chrome. Turning off the feature stops polling. The browser’s JavaScript permission is separate and remains set until you change it. |
| Weather | The weather page asks for Location Services first. Once allowed, opening the page or pressing refresh sends latitude and longitude rounded to one decimal place to Open-Meteo, at most every 15 minutes unless you press refresh. |
| Calendar and Mirror | The calendar view requests calendar access for upcoming events. Mirror uses a local camera preview. Neither feature uploads content. |
| Sound and Beat Glow | Audio taps process playback in memory. Music EQ can create a preset named Aftertone. The app attempts to restore the previous selection when disabled or on normal quit. |
| Keys | Input Monitoring lets key presses trigger local sounds and animation outside Aftertone. Aftertone does not save or transmit typed characters. Monitoring pauses during detected screen lock. |
| Desktop and lock | Artwork, song names and lyrics can be visible to others. Turn off these surfaces for privacy. |

Network providers receive normal request details including your IP address. The app uses an ephemeral session without a persistent HTTP cache or cookie store. Provider retention is outside Aftertone’s control.

Global playback shortcuts register three key combinations with macOS only when enabled. They do not require Input Monitoring. The preferred display identifier stays on the Mac.

Settings exported as JSON include appearance, layout, display options for Island pages and Low Power Mode. They exclude notes, imported lyrics, single-song timing, the chosen monitor, keyboard shortcuts, playback connections and EQ recovery data.

Settings and Island notes are stored locally in the preferences domain `io.github.ishu7w.Aftertone`. On first launch, version 0.4 copies recognized settings and notes from `local.allmac.needle-replica` without deleting the original domain. A timing adjustment for one song is stored there with that song's player identifier. Reset removes it. Clear notes in the Island. Lyrics found online are kept under `~/Library/Caches/Aftertone/Lyrics/`, for up to 600 songs, so they show without another lookup. Their file names do not reveal the song. Choose Clear beside Saved Lyrics in Lyrics settings to remove them. Imported timed lyrics are stored under `~/Library/Application Support/Aftertone/Lyrics/`. If a track has no new import, Aftertone also checks `~/Library/Application Support/Needle Replica/Lyrics/`. To remove imports, quit Aftertone and move the corresponding files to Trash. To uninstall, turn off Open at Login and the equalizer, quit and remove the app. Preferences and imports can survive removal.
