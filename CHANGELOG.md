# Changelog

## 0.6.0

### Lyrics

- Added lyrics in the notch. The line being sung lights up under it while you work, steps aside in long breaks and while music is paused, and glides along with the voice when it is long. This is off until you turn on Lyrics in the Notch, in the menu bar menu or in Island settings.
- Full-screen lyrics have a player. Move the pointer to see the cover, the controls, a seek bar and a row of styles, backgrounds and timing. It leaves after a moment, together with the pointer.
- Full-screen lyrics answer to keys. Space plays and pauses, the arrows move five seconds, Command with an arrow changes the song, S and B change the style and the background, plus and minus move the words, and Escape closes.
- In Lines, click a line to jump to it.
- Smoothed every lyric style. Light glides from word to word without stops, new lines take over while old ones are still moving, and words settle without a wobble.
- Rebuilt Stars. Each word lights its own star, and a spark flies ahead and lands as the word is sung. Stars go in every direction, some near and some far, with big and small words. Lines pass behind the words, and a new constellation forms while the old one leaves. Scatter in Lyrics settings decides how much of the screen it uses.
- Rebuilt the Cover background. The cover becomes slow, soft light behind the words, and the cover itself stays sharp beside or below them. Very dark and very bright covers both keep the words readable. It also uses less power.
- Aura is one wide light that fits every screen size. Its color blends into the next when the song changes.
- When the song changes, the old words fade out before the new ones appear, and the cover and its light cross over.
- Large words appear without a hitch. They are drawn ahead of time and in the colors of your display.
- Lyrics appear sooner. The exact match and the search now run at the same time.
- Lyrics found online are saved on the Mac, so a song you played before shows them at once and without a connection. Saved Lyrics in Lyrics settings clears them.
- Changing the lyric style while music is paused no longer leaves the screen empty.
- Very long lines wrap or shrink instead of running off the screen. Lines from right to left light up in reading order, and the Terminal cursor follows wide letters such as Japanese.
- While full-screen lyrics are out of sight they rest, and the words catch up when they are back.
- The player stays on screen while VoiceOver is on or Aftertone still needs access, and its text is easier to read on the White background.
- Keep Screen On works only while lyrics are on screen and music plays.

### Island

- Swipe left or right with two fingers on the closed Island to change the song. Turn off Swipe to Change Songs in Island settings if you do not want it.
- Rebuilt every Island page. Rest the pointer on a dot to see where it leads.
- The timer counts down beside your music, can be paused or given another minute, and rings three times. Scroll, drag or click its digits to set it.
- Weather shows the high, the low, how it feels and the chance of rain, with night icons and your own unit. It refreshes when you open the page.
- Calendar shows what is running now, counts down to the next event and names days and hours clearly. All-day events come last, and canceled or declined ones stay out.
- Notes can be copied, and a cleared note can be brought back.
- The headphones icon has its own room beside the notch.
- The Island opens and closes as one piece. Nothing is cut off at its sides, it no longer trembles by a pixel, and an old song title leaves before the new one arrives. It also gives the keyboard back when it closes.
- Play, pause and seeking respond at once instead of waiting for the player.
- Copy, paste, cut, undo and Select All work in Notes and other text fields.
- Many more headphones are recognized, such as Sony, Bose and Beats models. Speakers are no longer mistaken for them, and every output has a fitting picture.

### Window, menu and lock screen

- Aftertone has a new logo, Echo: a bright tone and what stays after it. The menu bar and the window show it in one color, and the smallest sizes have a drawing of their own.
- Redesigned the main window. Now Playing is a full player whose record slides out of its sleeve while music plays, and every page shares one look and moves smoothly.
- The menu bar menu shows the song with its controls, and check marks for what is on.
- Redesigned the lock screen card. It is made of glass in the colors of the cover, with the record behind it or the words beside it. The preview shows the same card, and it uses about a fifth of the power.
- The desktop scene, full-screen lyrics and the lock screen card fade in and out. Every part of the desktop scene crosses over together when the song changes. In Sleeve, the record slides out to play.
- The Desktop Scene switch shows and hides the scene by itself, and the app remembers it. Clicking the cover in the open Island does the same.
- The main window has a close button, and Command-W closes it. Settings come to the front, also from full-screen lyrics.
- Opening a new version closes the old one that is still running.

### Light, sound and power

- Beat Glow stops listening a few seconds after the music pauses, so the Mac can sleep. It rests while the display sleeps and recovers when macOS restarts its audio service.
- Beat Glow uses far less power while another app keeps the speakers open without playing anything.
- Beat Glow stays on as a steady light when macOS lets no sound through, and its settings show where to allow it. Before, it stayed dark without a word.
- The limit of three bright flashes in any second now counts all displays and previews together.
- The Spotify equalizer starts without holding up the app.
- Song changes no longer interrupt animations. Covers, colors and lyric timing are prepared in the background.
- Aftertone also saves power while macOS is in Low Power Mode, and checks nothing while no player is open.

### Fixes

- A song no longer disappears when Spotify or Music is busy for a moment, and skipping quickly never mixes up titles, covers and lyrics.
- Covers and song lengths that a player reports late still arrive.
- Volume, shuffle and repeat stay when a player misses one answer.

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
