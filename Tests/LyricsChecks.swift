import Foundation

@main
struct LyricsChecks {
    @MainActor static func main() async throws {
        try await checkInterface()
        try await checkDailyUse()
        checkMotion()
        await checkControls()
        checkMenu()
        checkSwipes()
        checkSettings()
        await checkLock()
        try await checkCore()
        try checkIsland()
        // A mistake in the drawing code of the cover light would only show as a missing effect, so compile it here.
        let light = await CoverGlowView.works()
        precondition(light, "The cover light could not be prepared")
        var seek = SeekState()
        seek.begin(trackID: "first", position: 20)
        let old = seek.revision
        seek.begin(trackID: "first", position: 40)
        precondition(!seek.finish(old))
        precondition(seek.position(for: "first") == 40 && seek.position(for: "other") == nil)
        let latest = seek.revision
        precondition(seek.finish(latest) && !seek.finish(latest))
        seek.begin(trackID: "first", position: 60)
        let beforeTrackChange = seek.revision
        seek.invalidate()
        precondition(!seek.finish(beforeTrackChange) && seek.position(for: "first") == nil)
        try await checkProvider()
        checkAudio()
        if #available(macOS 14.2, *) { try checkFilter() }
        precondition(LyricsClient.parse("[00:60]invalid").isEmpty)
        precondition(LyricsClient.parse("[offset:-999999999]\n[00:01]invalid").isEmpty)
        let expanded = String(repeating: "[00:01]", count: 1000) + String(repeating: "A", count: 3000)
        precondition(LyricsClient.parse(expanded).isEmpty)
        precondition(LyricsClient.parse("[00:02][00:01]repeat").map(\.time) == [1, 2])
        let lines = LyricsClient.parse("[offset:100]\n[00:02.00]<00:02.00>One <00:02.40>two")
        precondition(lines.count == 1 && lines[0].text == "One two")
        precondition(abs(lines[0].time - 1.9) < 0.001 && lines[0].wordOffsets.count == 2)

        var cache = LyricCache()
        cache.store(([], false), for: "missing", now: 0)
        cache.store(([], true), for: "untimed", now: 0)
        cache.store((lines, true), for: "synced", now: 0)
        precondition(cache.lookup("missing", now: 299) != nil)
        precondition(cache.lookup("missing", now: 300) == nil)
        precondition(cache.lookup("untimed", now: 300) == nil)
        precondition(cache.lookup("synced", now: 600)?.lines == lines)
        cache.remove("synced")
        precondition(cache.lookup("synced", now: 600) == nil)

        for index in 0...64 {
            cache.store((lines, true), for: String(index), now: Double(index))
        }
        precondition(cache.lookup("0", now: 65) == nil)
        precondition(cache.lookup("1", now: 65)?.lines == lines)
        precondition(cache.lookup("64", now: 65)?.lines == lines)

        let valid = #"{"id":"test","title":"Test","artist":"","duration":90,"position":0.5,"playing":true}"#
        let invalid = #"{"id":"test","title":"Test","artist":"","duration":90,"position":-1,"playing":true}"#
        precondition(BrowserMedia.decode(valid)?.position == 0.5)
        precondition(BrowserMedia.decode(invalid) == nil)
        print("Audio buffers, seek ordering, provider fixtures, lyrics parsing, cache expiry, retry invalidation, eviction and browser timing checks passed.")
    }
}
