import Testing
@testable import Velvet

@Suite struct ShownVideosTests {
    @Test func onlyVideosFromBeforeTheRefreshAreSkipped() {
        var shown = ShownVideos()
        shown.note("a")
        #expect(shown.isEmpty)
        #expect(!shown.wasRecent("a")) // still the same feed: scrolling back must not hide it
        shown.startOver()
        #expect(!shown.isEmpty)
        #expect(shown.wasRecent("a"))
        #expect(!shown.wasRecent("b"))
    }

    @Test func aVideoMayComeBackAfterAFewRefreshes() {
        var shown = ShownVideos()
        shown.note("a")
        for _ in 0..<ShownVideos.refreshes { shown.startOver(); #expect(shown.wasRecent("a")) }
        shown.startOver()
        #expect(!shown.wasRecent("a"))
        #expect(shown.isEmpty)
    }
}
