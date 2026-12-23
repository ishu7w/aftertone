# Changelog

## 0.5.0

- Song changes, play and pause appear as soon as Spotify or Music reports them. Regular checks run less often.
- Added volume, shuffle and repeat to the open Island for Spotify and Music.
- The compact Island names a new song for three seconds. Turn off Song Name in Island settings to hide it.
- Lyrics and the Island now say when Aftertone has no access to Spotify or Music, and offer a Connect button. If access was refused earlier, Connect opens the right page in System Settings.
- The main window opens by itself only on the first launch. Open it later from the menu bar.
- Redesigned the open Island. The cover is larger, spacing is even, and the bars use the cover's color. The small record grows into the cover, rows follow it in, and buttons respond to the pointer and to clicks.
- Rebuilt the lyric animations. Lines slide and light up from left to right, words flow from next to now to past, stars draw their own links, and Terminal types each letter. Breaks count down with three dots.
- The Cover background for lyrics is now liquid glass. The cover stays visible and flows like water, and clear drops circle the words and merge when they meet. It rests while music is paused or other windows cover it.
- Animated lyrics use far less power. In our test, Stars fell from 25% to under 1% of one processor core. Desktop lyrics rest while other windows cover them.
- Lyrics follow a steadier clock. Word timing learns the singer's pace from the song and counts syllables. Lyrics providers give line times only, so word timing stays an estimate.
- Added a timing adjustment for a single song, in the full-screen lyrics view and in Lyrics settings.
- Beat Glow hears kicks and snares separately and gives each its own color from the cover. Harder hits are brighter, the fade follows the tempo, and a faint light follows the loudness between beats.
- Beat Glow waits for the delay your speakers or headphones report, so light and sound arrive together.
- Beat Glow shows at most three bright flashes in any second. Reduce Motion makes them softer and slower.
- Lyrics are found for more remasters, radio edits and titles with different punctuation. A failed lookup is tried again during the song.
- Album colors come from the two strongest colors in the cover. Gray covers stay neutral.
- Island motion follows the display's refresh rate. Playback bars, turning records and the moving cover background no longer use the app's own drawing time.
- Album covers retry once after a failed download and no longer flash blank between songs.

## 0.4.0

- Added optional global controls for previous, play or pause, and next. Enable them in General.
- Added an album-tinted Island, adjustable width, a preferred display and Low Power Mode.
- Added drag-and-drop for timed lyrics and validated JSON import and export for appearance and layout.
- Separated the audio output button from Next. Clarified the online lookup triggered by lock-screen lyrics.
- Kept the original Music equalizer settings available for retry after a failed restoration.
- Reduced animation refresh rates, limited build backups and expanded automated checks for settings and the Island.
- Renamed the executable and preferences domain. Existing preferences are copied once and older imported lyrics remain readable. Review login items and macOS permissions after upgrading.

## 0.3.0

Initial public source version with Spotify and Music controls, synchronized lyrics, the Island, desktop scenes, Beat Glow and local universal packaging.
