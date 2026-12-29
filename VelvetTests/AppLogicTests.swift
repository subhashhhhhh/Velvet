import AppKit
import Foundation
import Testing
@testable import Velvet

// MARK: - Test host

@MainActor
@Suite struct TestHostTests {
    /// The tests load into Velvet.app. It must not come up as a second, signed-in Velvet.
    @Test func theHostAppShowsNoWindowWhileTesting() {
        #expect(NSApp.windows.filter(\.isVisible).isEmpty)
    }
}

// MARK: - Preferences

@MainActor
@Suite struct PreferencesTests {
    private let suiteName = "velvet-tests-\(UUID().uuidString)"

    /// An empty store that looks like an install that has run before (the tools' daily check
    /// was recorded), unless `freshInstall` is set.
    private func withDefaults(freshInstall: Bool = false, _ body: (UserDefaults) throws -> Void) rethrows {
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        if !freshInstall { defaults.set(Date(), forKey: "tools.lastUpdateCheck") }
        try body(defaults)
    }

    // MARK: First run

    @Test func aFreshInstallStartsTheWelcomeFlowWithAlertsOff() {
        withDefaults(freshInstall: true) { d in
            let p = Preferences(defaults: d)
            #expect(p.isFreshInstall)
            #expect(p.hasSeenWelcome == false)
            #expect(p.uploadAlerts == false)
        }
    }

    /// Quitting halfway through the welcome flow brings it back, with the same choices.
    @Test func anUnfinishedWelcomeFlowComesBackOnTheNextLaunch() {
        withDefaults(freshInstall: true) { d in
            _ = Preferences(defaults: d)
            let second = Preferences(defaults: d)
            #expect(second.hasSeenWelcome == false)
            #expect(second.uploadAlerts == false)
            #expect(!second.isFreshInstall)
        }
    }

    @Test func finishingTheWelcomeFlowIsRemembered() {
        withDefaults(freshInstall: true) { d in
            let p = Preferences(defaults: d)
            p.hasSeenWelcome = true
            p.uploadAlerts = true
            let next = Preferences(defaults: d)
            #expect(next.hasSeenWelcome)
            #expect(next.uploadAlerts)
        }
    }

    @Test func anInstallFromBeforeTheWelcomeFlowSkipsIt() {
        withDefaults { d in
            let p = Preferences(defaults: d)
            #expect(!p.isFreshInstall)
            #expect(p.hasSeenWelcome)
            #expect(p.uploadAlerts == true)
        }
    }

    /// "Reset all" is for a user who already uses Velvet; it must not send them back
    /// through the welcome flow.
    @Test func resetAllDoesNotBringTheWelcomeFlowBack() {
        withDefaults(freshInstall: true) { d in
            let p = Preferences(defaults: d)
            p.hasSeenWelcome = true
            p.resetAll()
            #expect(p.hasSeenWelcome)
            #expect(Preferences(defaults: d).hasSeenWelcome)
        }
    }

    // MARK: Values

    @Test func defaults() {
        withDefaults { d in
            let p = Preferences(defaults: d)
            #expect(p.startPage == .home)
            #expect(p.showShortsShelf == true)
            #expect(p.shortsAfterRows == 3)
            #expect(p.videosPerRow == 3)
            #expect(p.videosPerRowSidebarHidden == 4)
            #expect(p.hideWatched == false)
            #expect(p.hideMembersOnly == false)
            #expect(p.hidePromotions == true)
            #expect(p.quality == .p1080)
            #expect(p.codec == .auto)
            #expect(p.defaultSpeed == 1.0)
            #expect(p.autoplay == true)
            #expect(p.hardwareDecoding == true)
            #expect(p.bufferMB == 150)
            #expect(p.pipStyle == .floating)
            #expect(p.autoCaptions == false)
            #expect(p.transcribeCaptions == false)
            #expect(p.theaterMode == false)
            #expect(p.sponsorBlockEnabled == true)
            #expect(p.sponsorBlockServer == "https://sponsor.ajay.app")
            #expect(p.deArrowTitles == true)
            #expect(p.deArrowThumbnails == .random)
            #expect(p.jsRuntime == .deno)
            #expect(p.appearance == .system)
            #expect(p.searchSuggestions == true)
            #expect(p.hideBreakingNews == false)
            #expect(p.audioDelayMs == 0)
            #expect(p.splitStreams == true)
            #expect(p.hdr == true)
            #expect(p.showDislikes == true)
            #expect(p.hideAIChannels == false)
            #expect(p.hideAILikely == false)
            #expect(p.seriesTracking == true)
            #expect(p.uploadAlerts == true)
            #expect(p.checkAppUpdates == true)
            #expect(p.downloadsEnabled == true)
            #expect(p.offerCopiedLinks == true)
            for category in SponsorCategory.allCases {
                #expect(p.sponsorAction(for: category) == category.defaultAction)
            }
        }
    }

    /// Sets every preference away from its default.
    private func changeEverything(_ p: Preferences) {
        p.startPage = .history
        p.showShortsShelf = false
        p.shortsAfterRows = 5
        p.videosPerRow = 2
        p.videosPerRowSidebarHidden = 6
        p.hideWatched = true
        p.hideMembersOnly = true
        p.hidePromotions = false
        p.quality = .p720
        p.codec = .h264
        p.defaultSpeed = 1.75
        p.autoplay = false
        p.hardwareDecoding = false
        p.bufferMB = 64
        p.prefetchOnHover = false
        p.autoPictureInPicture = false
        p.pipOnScroll = false
        p.pipOnNavigate = false
        p.pipStyle = .system
        p.autoCaptions = true
        p.transcribeCaptions = true
        p.queueAutoAdvance = false
        p.theaterMode = true
        p.uploadAlerts = false
        p.notificationCheckMinutes = 30
        p.sponsorBlockEnabled = false
        p.sponsorActions[.sponsor] = .ignore
        p.sponsorActions[.filler] = .skip
        p.showSkipNotice = false
        p.sponsorBlockServer = "https://example.com"
        p.deArrowTitles = false
        p.deArrowThumbnails = .off
        p.deArrowOriginalOnHover = false
        p.jsRuntime = .bun
        p.autoUpdateTools = false
        p.appearance = .dark
        p.searchSuggestions = false
        p.searchHistoryFromMyActivity = false
        p.hideBreakingNews = true
        p.audioDelayMs = 120
        p.splitStreams = false
        p.hdr = false
        p.showDislikes = false
        p.hideAIChannels = true
        p.hideAILikely = true
        p.seriesTracking = false
        p.checkAppUpdates = false
        p.downloadsEnabled = false
        p.offerCopiedLinks = false
    }

    /// Every stored preference, as comparable text, so a forgotten one shows up by name.
    private func snapshot(_ p: Preferences) -> [String: String] {
        [
            "startPage": "\(p.startPage)", "showShortsShelf": "\(p.showShortsShelf)", "shortsAfterRows": "\(p.shortsAfterRows)",
            "videosPerRow": "\(p.videosPerRow)", "videosPerRowSidebarHidden": "\(p.videosPerRowSidebarHidden)",
            "hideWatched": "\(p.hideWatched)", "hideMembersOnly": "\(p.hideMembersOnly)", "hidePromotions": "\(p.hidePromotions)",
            "quality": "\(p.quality)", "codec": "\(p.codec)", "defaultSpeed": "\(p.defaultSpeed)", "autoplay": "\(p.autoplay)",
            "hardwareDecoding": "\(p.hardwareDecoding)", "bufferMB": "\(p.bufferMB)", "prefetchOnHover": "\(p.prefetchOnHover)",
            "autoPictureInPicture": "\(p.autoPictureInPicture)", "pipOnScroll": "\(p.pipOnScroll)", "pipOnNavigate": "\(p.pipOnNavigate)",
            "pipStyle": "\(p.pipStyle)", "autoCaptions": "\(p.autoCaptions)", "transcribeCaptions": "\(p.transcribeCaptions)", "queueAutoAdvance": "\(p.queueAutoAdvance)",
            "theaterMode": "\(p.theaterMode)", "uploadAlerts": "\(p.uploadAlerts)", "notificationCheckMinutes": "\(p.notificationCheckMinutes)",
            "sponsorBlockEnabled": "\(p.sponsorBlockEnabled)",
            "sponsorActions": SponsorCategory.allCases.map { "\($0)=\(p.sponsorAction(for: $0))" }.joined(separator: ","),
            "showSkipNotice": "\(p.showSkipNotice)", "sponsorBlockServer": p.sponsorBlockServer,
            "deArrowTitles": "\(p.deArrowTitles)", "deArrowThumbnails": "\(p.deArrowThumbnails)",
            "deArrowOriginalOnHover": "\(p.deArrowOriginalOnHover)", "jsRuntime": "\(p.jsRuntime)", "autoUpdateTools": "\(p.autoUpdateTools)",
            "appearance": "\(p.appearance)", "searchSuggestions": "\(p.searchSuggestions)",
            "searchHistoryFromMyActivity": "\(p.searchHistoryFromMyActivity)", "hideBreakingNews": "\(p.hideBreakingNews)",
            "audioDelayMs": "\(p.audioDelayMs)", "splitStreams": "\(p.splitStreams)", "hdr": "\(p.hdr)",
            "showDislikes": "\(p.showDislikes)", "hideAIChannels": "\(p.hideAIChannels)", "hideAILikely": "\(p.hideAILikely)",
            "seriesTracking": "\(p.seriesTracking)", "checkAppUpdates": "\(p.checkAppUpdates)",
            "downloadsEnabled": "\(p.downloadsEnabled)", "offerCopiedLinks": "\(p.offerCopiedLinks)",
        ]
    }

    @Test func everyPreferenceSurvivesARelaunch() {
        withDefaults { d in
            let fresh = snapshot(Preferences(defaults: d))
            let p = Preferences(defaults: d)
            changeEverything(p)
            let changed = snapshot(p)
            // The helper really does move every preference off its default.
            for (key, value) in changed { #expect(value != fresh[key], "\(key) was not changed by the test") }
            let reloaded = snapshot(Preferences(defaults: d))
            for (key, value) in changed { #expect(reloaded[key] == value, "\(key) did not persist") }
        }
    }

    @Test func resetAllRestoresEveryDefaultAndClearsStorage() {
        withDefaults { d in
            let fresh = snapshot(Preferences(defaults: d))
            let p = Preferences(defaults: d)
            changeEverything(p)
            p.resetAll()
            let afterReset = snapshot(p)
            for (key, value) in fresh { #expect(afterReset[key] == value, "\(key) was not reset") }
            let reloaded = snapshot(Preferences(defaults: d))
            for (key, value) in fresh { #expect(reloaded[key] == value, "\(key) came back after a relaunch") }
        }
    }

    @Test func unknownStoredValuesFallBackToDefaults() {
        withDefaults { d in
            d.set("not-a-page", forKey: "settings.startPage")
            d.set(999, forKey: "settings.quality")
            d.set("hevc", forKey: "settings.codec")
            d.set("hologram", forKey: "settings.pipStyle")
            d.set("node", forKey: "settings.jsRuntime")
            d.set("sometimes", forKey: "settings.deArrowThumbnails")
            d.set("yes please", forKey: "settings.autoplay")
            d.set(Data("not json".utf8), forKey: "settings.sponsorActions")
            let p = Preferences(defaults: d)
            #expect(p.startPage == .home)
            #expect(p.quality == .p1080)
            #expect(p.codec == .auto)
            #expect(p.pipStyle == .floating)
            #expect(p.jsRuntime == .deno)
            #expect(p.deArrowThumbnails == .random)
            #expect(p.autoplay == true)
            #expect(p.sponsorAction(for: .sponsor) == .skip)
        }
    }

    /// A saved action table from an older version (fewer categories) keeps its choices and
    /// gets defaults for the rest.
    @Test func aPartialSponsorTableIsMergedWithDefaults() throws {
        try withDefaults { d in
            d.set(try JSONEncoder().encode([SponsorCategory.sponsor: SponsorAction.ask]), forKey: "settings.sponsorActions")
            let p = Preferences(defaults: d)
            #expect(p.sponsorAction(for: .sponsor) == .ask)
            #expect(p.sponsorAction(for: .intro) == .ask)
            #expect(p.sponsorAction(for: .filler) == .ignore)
            #expect(p.sponsorActions.count == SponsorCategory.allCases.count)
        }
    }

    /// The grid and the player read these numbers directly; a hand-edited or corrupt value
    /// must not reach them.
    @Test func outOfRangeNumbersAreNotAccepted() {
        withDefaults { d in
            d.set(0, forKey: "settings.videosPerRow")
            d.set(-3, forKey: "settings.videosPerRowSidebarHidden")
            d.set(0.0, forKey: "settings.defaultSpeed")
            d.set(-50, forKey: "settings.bufferMB")
            d.set(0, forKey: "settings.notificationCheckMinutes")
            let p = Preferences(defaults: d)
            #expect(p.videosPerRow >= 1)
            #expect(p.videosPerRowSidebarHidden >= 1)
            #expect(p.defaultSpeed > 0)
            #expect(p.bufferMB > 0)
            #expect(p.notificationCheckMinutes >= 1)
        }
    }

    @Test func feedFilters() {
        withDefaults { d in
            let p = Preferences(defaults: d)
            let watched = Video(id: "a", title: "t", watchedFraction: 0.95)
            let started = Video(id: "b", title: "t", watchedFraction: 0.89)
            var members = Video(id: "c", title: "t")
            members.isMembersOnly = true
            #expect(p.shows(watched) && p.shows(started) && p.shows(members))
            p.hideWatched = true
            #expect(!p.shows(watched))
            #expect(p.shows(started))
            #expect(!p.shows(Video(id: "d", title: "t", watchedFraction: 0.9)))
            #expect(p.shows(Video(id: "e", title: "t")))
            p.hideMembersOnly = true
            #expect(!p.shows(members))
        }
    }

    @Test func deArrowIsOnWhenEitherPartIs() {
        withDefaults { d in
            let p = Preferences(defaults: d)
            p.deArrowTitles = false; p.deArrowThumbnails = .off
            #expect(!p.deArrowEnabled)
            p.deArrowThumbnails = .submitted
            #expect(p.deArrowEnabled)
            p.deArrowThumbnails = .off; p.deArrowTitles = true
            #expect(p.deArrowEnabled)
        }
    }

    @Test func qualityLabelsAndCaps() {
        #expect(VideoQuality.auto.maxHeight == nil)
        #expect(VideoQuality.p2160.maxHeight == 2160)
        #expect(VideoQuality.p360.maxHeight == 360)
        #expect(VideoQuality.p2160.label == "2160p (4K)")
        #expect(VideoQuality.p720.label == "720p")
        #expect(VideoQuality.auto.label == "Best for This Display")
    }
}

// MARK: - Grid

@MainActor
@Suite struct VideoGridTests {
    private func prefs(perRow: Int, hidden: Int, _ body: (Preferences) -> Void) {
        let name = "velvet-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let p = Preferences(defaults: d)
        p.videosPerRow = perRow
        p.videosPerRowSidebarHidden = hidden
        body(p)
    }

    @Test func aWideGridUsesTheSetting() {
        prefs(perRow: 3, hidden: 5) { p in
            #expect(VideoGrid.columns(GridLayout(width: 2000, sidebarCollapsed: false), prefs: p) == 3)
            #expect(VideoGrid.columns(GridLayout(width: 2000, sidebarCollapsed: true), prefs: p) == 5)
        }
    }

    @Test func anUnmeasuredGridUsesTheSetting() {
        prefs(perRow: 4, hidden: 6) { p in
            #expect(VideoGrid.columns(GridLayout(), prefs: p) == 4)
            #expect(VideoGrid.columns(GridLayout(width: 0, sidebarCollapsed: true), prefs: p) == 6)
        }
    }

    /// n columns need n cards of at least 170pt, n − 1 gaps of 14pt and 20pt padding each side.
    @Test(arguments: [(1, 210.0), (2, 394.0), (3, 578.0), (4, 762.0), (5, 946.0)])
    func aNarrowGridFitsAsManyReadableCardsAsItCan(_ columns: Int, _ minimumWidth: Double) {
        prefs(perRow: 8, hidden: 8) { p in
            #expect(VideoGrid.columns(GridLayout(width: minimumWidth), prefs: p) == columns)
            #expect(VideoGrid.columns(GridLayout(width: minimumWidth + 100), prefs: p) == columns)
            if columns > 1 {
                #expect(VideoGrid.columns(GridLayout(width: minimumWidth - 1), prefs: p) == columns - 1)
            }
        }
    }

    @Test func thereIsAlwaysAtLeastOneColumn() {
        prefs(perRow: 3, hidden: 4) { p in
            #expect(VideoGrid.columns(GridLayout(width: 1), prefs: p) == 1)
            #expect(VideoGrid.columns(GridLayout(width: 100), prefs: p) == 1)
        }
    }

    @Test func gridItemsMatchTheColumnCount() {
        #expect(VideoGrid.gridItems(4).count == 4)
        #expect(VideoGrid.gridItems(1).count == 1)
        #expect(VideoGrid.contentInset == 26)
    }

    @Test func trackerKeysSeparateTheTwoGrids() {
        #expect(GridTracker.key("abc", grid: 0) != GridTracker.key("abc", grid: 1))
        #expect(GridTracker.key("abc", grid: 0) == GridTracker.key("abc", grid: 0))
    }
}

// MARK: - Session

private func cookie(_ name: String, _ value: String, domain: String = ".youtube.com", path: String = "/",
                    expires: Date? = Date().addingTimeInterval(86_400), secure: Bool = true) -> StoredCookie {
    var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: path]
    if let expires { properties[.expires] = expires }
    if secure { properties[.secure] = "TRUE" }
    return StoredCookie(HTTPCookie(properties: properties)!)
}

/// A whole-second expiry 30 days out. Foundation caps cookie lifetimes at about 400 days, so
/// a far-future date does not survive `HTTPCookie`.
private let soon = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 30 * 86_400).rounded())

@Suite struct CookieTests {
    @Test func storedCookieCopiesTheCookie() {
        let expires = soon
        let c = cookie("SID", "abc", domain: ".youtube.com", path: "/feed", expires: expires)
        #expect(c.name == "SID")
        #expect(c.value == "abc")
        #expect(c.domain == ".youtube.com")
        #expect(c.path == "/feed")
        #expect(c.expires == expires)
        #expect(c.secure)
        #expect(!c.isExpired)
    }

    @Test func expiry() {
        #expect(cookie("A", "1", expires: Date().addingTimeInterval(-60)).isExpired)
        #expect(!cookie("A", "1", expires: Date().addingTimeInterval(60)).isExpired)
        #expect(!cookie("A", "1", expires: nil).isExpired)   // a session cookie
    }

    @Test(arguments: [
        (".youtube.com", "www.youtube.com", true), (".youtube.com", "youtube.com", true), ("youtube.com", "m.youtube.com", true),
        (".youtube.com", "music.youtube.com", true), (".google.com", "accounts.google.com", true),
        (".youtube.com", "notyoutube.com", false), (".youtube.com", "youtube.com.evil.example", false),
        (".youtube.com", "google.com", false), ("www.youtube.com", "youtube.com", false), (".youtube.com", "", false),
    ])
    func domainMatching(_ domain: String, _ host: String, _ matches: Bool) {
        #expect(cookie("A", "1", domain: domain).matches(host: host) == matches)
    }

    @Test func keyIdentifiesACookieAcrossDotAndNoDotDomains() {
        #expect(cookie("SID", "1", domain: ".youtube.com").key == cookie("SID", "2", domain: "youtube.com").key)
        #expect(cookie("SID", "1").key != cookie("HSID", "1").key)
        #expect(cookie("SID", "1", path: "/").key != cookie("SID", "1", path: "/feed").key)
        #expect(cookie("SID", "1", domain: ".youtube.com").key != cookie("SID", "1", domain: ".google.com").key)
    }
}

@Suite struct AuthorizationTests {
    private let origin = "https://www.youtube.com"
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    // Expected digests were computed with `shasum`, not with the app's code:
    // sha1("1700000000 <secret> https://www.youtube.com").

    @Test func sapisidHash() {
        let auth = YouTubeSession.authorization(cookies: [cookie("SAPISID", "abc/DEF_123")], origin: origin, now: now)
        #expect(auth == "SAPISIDHASH 1700000000_d348e3cbc57ad4a9c7ba0fda856efe4edf39af42")
    }

    @Test func allThreeVariants() {
        let cookies = [cookie("SAPISID", "abc/DEF_123"), cookie("__Secure-1PAPISID", "one-P"), cookie("__Secure-3PAPISID", "three-P")]
        let auth = YouTubeSession.authorization(cookies: cookies, origin: origin, now: now)
        #expect(auth == "SAPISIDHASH 1700000000_d348e3cbc57ad4a9c7ba0fda856efe4edf39af42 "
            + "SAPISID1PHASH 1700000000_f1c3b1d775fcd1bae8d6a0e1808c38ca76a96339 "
            + "SAPISID3PHASH 1700000000_047f5e0f08d20fa764813153a313962e1b9927fa")
    }

    @Test func thirdPartyCookieStandsInForAMissingSapisid() {
        let auth = YouTubeSession.authorization(cookies: [cookie("__Secure-3PAPISID", "three-P")], origin: origin, now: now)
        #expect(auth == "SAPISIDHASH 1700000000_047f5e0f08d20fa764813153a313962e1b9927fa "
            + "SAPISID3PHASH 1700000000_047f5e0f08d20fa764813153a313962e1b9927fa")
    }

    @Test func noAuthCookiesNoHeader() {
        #expect(YouTubeSession.authorization(cookies: [], origin: origin, now: now) == nil)
        #expect(YouTubeSession.authorization(cookies: [cookie("SID", "x"), cookie("HSID", "y")], origin: origin, now: now) == nil)
    }

    @Test func theHashDependsOnTheOrigin() {
        let a = YouTubeSession.authorization(cookies: [cookie("SAPISID", "abc/DEF_123")], origin: origin, now: now)
        let b = YouTubeSession.authorization(cookies: [cookie("SAPISID", "abc/DEF_123")], origin: "https://music.youtube.com", now: now)
        #expect(a != b)
    }
}

// These tests never call `save()` or `absorb(...)`: both write the user's real session file.
@Suite struct SessionHeaderTests {
    private func session() -> YouTubeSession {
        YouTubeSession(cookies: [
            cookie("SID", "sid"), cookie("HSID", "hsid"), cookie("SAPISID", "sapisid"),
            cookie("OLD", "expired", expires: Date().addingTimeInterval(-3600)),
            cookie("NID", "google-only", domain: ".google.com"),
            cookie("LSID", "accounts-only", domain: "accounts.google.com"),
            cookie("SESSION", "no-expiry", expires: nil),
        ])
    }

    @Test func youtubeRequestsGetOnlyLiveYouTubeCookiesInAStableOrder() async {
        let headers = await session().headers(origin: "https://www.youtube.com")
        #expect(headers["Cookie"] == "HSID=hsid; SAPISID=sapisid; SESSION=no-expiry; SID=sid")
        #expect(headers["X-Goog-AuthUser"] == "0")
        #expect(headers["Authorization"]?.hasPrefix("SAPISIDHASH ") == true)
    }

    @Test func otherHostsDoNotReceiveYouTubeCookies() async {
        let google = await session().headers(origin: "https://accounts.google.com")
        #expect(google["Cookie"] == "LSID=accounts-only; NID=google-only")
        #expect(google["Authorization"] == nil)
        let stranger = await session().headers(origin: "https://example.com")
        #expect(stranger["Cookie"] == nil)
        #expect(stranger["Authorization"] == nil)
    }

    @Test func aRotatedCookieReplacesTheOldOne() async {
        let s = YouTubeSession(cookies: [cookie("SID", "old", domain: ".youtube.com"), cookie("SID", "new", domain: "youtube.com")])
        let jar = await s.cookies(for: "www.youtube.com")
        #expect(jar.map(\.value) == ["new"])
    }

    @Test func netscapeFileForYtDlp() async {
        let expires = soon
        let stamp = String(Int(expires.timeIntervalSince1970))
        let s = YouTubeSession(cookies: [
            cookie("SID", "sid", domain: ".youtube.com", expires: expires),
            cookie("LSID", "lsid", domain: "accounts.google.com", path: "/signin", expires: expires, secure: false),
            cookie("OLD", "expired", expires: Date().addingTimeInterval(-3600)),
            cookie("OTHER", "x", domain: ".example.com", expires: expires),
            cookie("SESSION", "s", domain: ".youtube.com", expires: nil),
        ])
        let lines = await s.netscapeCookieFile().split(separator: "\n").map(String.init)
        #expect(lines.first == "# Netscape HTTP Cookie File")
        #expect(Set(lines.dropFirst()) == [
            ".youtube.com\tTRUE\t/\tTRUE\t\(stamp)\tSID\tsid",
            "accounts.google.com\tFALSE\t/signin\tFALSE\t\(stamp)\tLSID\tlsid",
            ".youtube.com\tTRUE\t/\tTRUE\t0\tSESSION\ts",
        ])
    }
}

// MARK: - Rich text

@MainActor
@Suite struct RichTextTests {
    /// The link on each linked run, keyed by the run's text.
    private func links(_ text: String) -> [String: String] {
        let attributed = RichText.attributed(text)
        var out: [String: String] = [:]
        for run in attributed.runs {
            if let link = run.link { out[String(attributed[run.range].characters)] = link.absoluteString }
        }
        return out
    }

    @Test func plainTextHasNoLinksAndIsUnchanged() {
        let text = "Just some words, nothing else."
        #expect(String(RichText.attributed(text).characters) == text)
        #expect(links(text).isEmpty)
    }

    @Test func urlsOpenAsLinks() {
        let found = links("Docs at https://example.com/a?b=1 and more")
        #expect(found == ["https://example.com/a?b=1": "https://example.com/a?b=1"])
    }

    @Test(arguments: [("0:05", 5), ("2:05", 125), ("12:34", 754), ("1:02:03", 3723), ("10:00:00", 36000), ("00:00", 0)])
    func timestampsSeek(_ stamp: String, _ seconds: Int) {
        #expect(links("Starts at \(stamp), enjoy") == [stamp: "velvet-seek://\(seconds)"])
    }

    @Test func severalTimestampsEachGetTheirOwnLink() {
        #expect(links("0:00 Intro\n1:30 Middle\n1:05:00 End") == ["0:00": "velvet-seek://0", "1:30": "velvet-seek://90", "1:05:00": "velvet-seek://3900"])
    }

    @Test func textAroundAnEmojiKeepsItsLinksInTheRightPlace() {
        #expect(links("😀👍🏽 3:20 great") == ["3:20": "velvet-seek://200"])
        #expect(String(RichText.attributed("😀 3:20").characters) == "😀 3:20")
    }

    @Test(arguments: ["16:9 aspect", "Score 3:2", "ratio 1:1", "Bible 3:16:9:2", "1234:56", "12:345"])
    func thingsThatOnlyLookLikeTimestampsAreNotLinked(_ text: String) {
        #expect(links(text).isEmpty, "\(text) linked \(links(text))")
    }

    /// 0:75 is not a time: seconds and (with hours) minutes stop at 59.
    @Test(arguments: ["0:75", "5:60", "1:75:00", "2:99"])
    func impossibleTimesAreNotLinked(_ text: String) {
        #expect(links("see \(text) here").isEmpty)
    }

    @Test func aTimeInsideAUrlBelongsToTheUrl() {
        let found = links("https://example.com/watch?t=1:23 then 4:56")
        #expect(found["4:56"] == "velvet-seek://296")
        #expect(found.values.filter { $0.hasPrefix("velvet-seek") }.count == 1)
    }
}

// MARK: - Request tokens

@Suite struct TokenTests {
    /// Protobuf `{3: {1: videoId, 3: 0, 4: 1}}`, URL-safe base64; encoded independently of the app.
    @Test(arguments: [
        ("dQw4w9WgXcQ", "GhEKC2RRdzR3OVdnWGNRGAAgAQ=="),
        ("zzzzzzzzz~~", "GhEKC3p6enp6enp6en5-GAAgAQ=="),   // standard base64 would contain '+'
        ("???????????", "GhEKCz8_Pz8_Pz8_Pz8_GAAgAQ=="),   // standard base64 would contain '/'
    ])
    func shortsSeed(_ videoId: String, _ expected: String) {
        #expect(InnerTubeClient.shortsSeed(for: videoId) == expected)
    }

    @Test func deArrowThumbnailUrl() {
        #expect(DeArrowService.thumbnailURL(videoId: "dQw4w9WgXcQ", time: 12.5)
            == URL(string: "https://dearrow-thumb.ajay.app/api/v1/getThumbnail?videoID=dQw4w9WgXcQ&time=12.500"))
        #expect(DeArrowService.thumbnailURL(videoId: "a-b_c", time: 0)?.absoluteString.hasSuffix("videoID=a-b_c&time=0.000") == true)
    }
}
