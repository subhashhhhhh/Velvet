import AppKit
import Foundation
import Observation

// MARK: - Option types

nonisolated enum VideoQuality: Int, CaseIterable, Identifiable, Codable, Sendable {
    case auto = 0, p2160 = 2160, p1440 = 1440, p1080 = 1080, p720 = 720, p480 = 480, p360 = 360
    var id: Int { rawValue }
    var label: String { self == .auto ? "Best for This Display" : (self == .p2160 ? "2160p (4K)" : "\(rawValue)p") }
    /// Max height to request; nil means no cap.
    var maxHeight: Int? { self == .auto ? nil : rawValue }
}

nonisolated enum VideoCodec: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto, av1, vp9, h264
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: "Automatic"
        case .av1: "AV1"
        case .vp9: "VP9"
        case .h264: "H.264"
        }
    }
    var detail: String {
        switch self {
        case .auto: "Best quality the Mac can decode in hardware."
        case .av1: "Smallest files. Hardware decoding needs M3 or newer."
        case .vp9: "Good quality. Hardware decoded on Apple silicon and on most Intel Macs from 2017 on."
        case .h264: "Most compatible, but YouTube caps it at 1080p."
        }
    }
}

nonisolated enum JSRuntime: String, CaseIterable, Identifiable, Codable, Sendable {
    case deno, bun, quickjs
    var id: String { rawValue }
    var label: String {
        switch self {
        case .deno: "Deno (recommended)"
        case .bun: "Bun"
        case .quickjs: "QuickJS"
        }
    }
    var detail: String {
        switch self {
        case .deno: "Sandboxed and fast. yt-dlp's default; maintained until ~Oct 2027."
        case .bun: "Fast, but runs YouTube's code without a sandbox."
        case .quickjs: "Tiny (~2 MB) but slow on YouTube's player script."
        }
    }
}

nonisolated enum SponsorCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case sponsor, selfpromo, interaction, intro, outro, preview, music_offtopic, filler
    var id: String { rawValue }
    var label: String {
        switch self {
        case .sponsor: "Sponsor"
        case .selfpromo: "Self-Promotion"
        case .interaction: "Interaction Reminder"
        case .intro: "Intro"
        case .outro: "Endcards / Credits"
        case .preview: "Preview / Recap"
        case .music_offtopic: "Non-Music in Music Videos"
        case .filler: "Filler Tangent"
        }
    }
    var defaultAction: SponsorAction {
        switch self {
        case .sponsor, .selfpromo, .interaction: .skip
        case .intro, .outro, .preview, .music_offtopic: .ask
        case .filler: .ignore
        }
    }
}

nonisolated enum SponsorAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case skip, ask, ignore
    var id: String { rawValue }
    var label: String {
        switch self {
        case .skip: "Skip Automatically"
        case .ask: "Show Skip Button"
        case .ignore: "Do Nothing"
        }
    }
}

// MARK: - Store

/// All user preferences, persisted to UserDefaults on every change.
@Observable
final class Preferences {
    // General
    var startPage: Destination { didSet { save(startPage.rawValue, .startPage) } }
    /// Suggestions under the search box (and, signed in, your account's past searches).
    var searchSuggestions: Bool { didSet { save(searchSuggestions, .searchSuggestions) } }
    /// Read your full search history from Google My Activity (signed in).
    var searchHistoryFromMyActivity: Bool { didSet { save(searchHistoryFromMyActivity, .searchHistoryFromMyActivity) } }
    /// Light or dark for Velvet only (System follows macOS).
    var appearance: AppearanceMode { didSet { save(appearance.rawValue, .appearance); appearance.apply() } }

    // Feed
    var showShortsShelf: Bool { didSet { save(showShortsShelf, .showShortsShelf) } }
    var shortsAfterRows: Int { didSet { save(shortsAfterRows, .shortsAfterRows) } }
    /// Videos per row in grids while the sidebar shows, and while it's hidden.
    var videosPerRow: Int { didSet { save(videosPerRow, .videosPerRow) } }
    var videosPerRowSidebarHidden: Int { didSet { save(videosPerRowSidebarHidden, .videosPerRowSidebarHidden) } }
    /// Filters what the feeds show (watched, members-only).
    func shows(_ v: Video) -> Bool {
        !(hideWatched && (v.watchedFraction ?? 0) >= 0.9) && !(hideMembersOnly && v.isMembersOnly)
    }

    var hideWatched: Bool { didSet { save(hideWatched, .hideWatched) } }
    var hideMembersOnly: Bool { didSet { save(hideMembersOnly, .hideMembersOnly) } }
    var hidePromotions: Bool { didSet { save(hidePromotions, .hidePromotions) } }
    var hideBreakingNews: Bool { didSet { save(hideBreakingNews, .hideBreakingNews) } }

    // Playback
    var quality: VideoQuality { didSet { save(quality.rawValue, .quality) } }
    var codec: VideoCodec { didSet { save(codec.rawValue, .codec) } }
    var defaultSpeed: Double { didSet { save(defaultSpeed, .defaultSpeed) } }
    var autoplay: Bool { didSet { save(autoplay, .autoplay) } }
    var hardwareDecoding: Bool { didSet { save(hardwareDecoding, .hardwareDecoding) } }
    var bufferMB: Int { didSet { save(bufferMB, .bufferMB) } }
    var prefetchOnHover: Bool { didSet { save(prefetchOnHover, .prefetchOnHover) } }
    var autoPictureInPicture: Bool { didSet { save(autoPictureInPicture, .autoPictureInPicture) } }
    var pipOnScroll: Bool { didSet { save(pipOnScroll, .pipOnScroll) } }
    var pipOnNavigate: Bool { didSet { save(pipOnNavigate, .pipOnNavigate) } }
    var pipStyle: PiPStyle { didSet { save(pipStyle.rawValue, .pipStyle) } }
    var autoCaptions: Bool { didSet { save(autoCaptions, .autoCaptions) } }
    /// Make captions on this Mac (with the TypeWhisper app) when YouTube gives none.
    var transcribeCaptions: Bool { didSet { save(transcribeCaptions, .transcribeCaptions) } }
    var queueAutoAdvance: Bool { didSet { save(queueAutoAdvance, .queueAutoAdvance) } }
    /// The watch page's player spans the page (T). Remembered, like YouTube's.
    var theaterMode: Bool { didSet { save(theaterMode, .theaterMode) } }
    /// Delays the audio (milliseconds; negative plays it earlier), to match laggy Bluetooth audio.
    var audioDelayMs: Int { didSet { save(audioDelayMs, .audioDelayMs) } }
    /// Download high-bitrate video (1440p HDR, 4K) from two YouTube links at once.
    var splitStreams: Bool { didSet { save(splitStreams, .splitStreams) } }
    /// HDR videos in HDR on screens that can show it (else tone-mapped to SDR).
    var hdr: Bool { didSet { save(hdr, .hdr) } }
    /// Dislike counts from the Return YouTube Dislike API.
    var showDislikes: Bool { didSet { save(showDislikes, .showDislikes) } }
    /// Hide videos from channels on the AiSList community list of AI-generated channels.
    var hideAIChannels: Bool { didSet { save(hideAIChannels, .hideAIChannels) } }
    /// Notice series ("Part 3", "Episode 12"…), find the next episode and list them in History.
    var seriesTracking: Bool { didSet { save(seriesTracking, .seriesTracking) } }
    /// Also hide channels on AiSList's warnlist (likely, not confirmed).
    var hideAILikely: Bool { didSet { save(hideAILikely, .hideAILikely) } }

    // Notifications
    /// macOS notifications for new items in your YouTube inbox (uploads from belled channels).
    var uploadAlerts: Bool { didSet { save(uploadAlerts, .uploadAlerts) } }
    var notificationCheckMinutes: Int { didSet { save(notificationCheckMinutes, .notificationCheckMinutes) } }

    // SponsorBlock
    var sponsorBlockEnabled: Bool { didSet { save(sponsorBlockEnabled, .sponsorBlockEnabled) } }
    var sponsorActions: [SponsorCategory: SponsorAction] { didSet { saveCodable(sponsorActions, .sponsorActions) } }
    var showSkipNotice: Bool { didSet { save(showSkipNotice, .showSkipNotice) } }
    var sponsorBlockServer: String { didSet { save(sponsorBlockServer, .sponsorBlockServer) } }

    // DeArrow
    var deArrowTitles: Bool { didSet { save(deArrowTitles, .deArrowTitles) } }
    var deArrowThumbnails: DeArrowThumbnailMode { didSet { save(deArrowThumbnails.rawValue, .deArrowThumbnails) } }
    var deArrowOriginalOnHover: Bool { didSet { save(deArrowOriginalOnHover, .deArrowOriginalOnHover) } }
    var deArrowEnabled: Bool { deArrowTitles || deArrowThumbnails != .off }

    // Advanced
    var jsRuntime: JSRuntime { didSet { save(jsRuntime.rawValue, .jsRuntime) } }
    var autoUpdateTools: Bool { didSet { save(autoUpdateTools, .autoUpdateTools) } }
    /// Look for a newer Velvet on GitHub once a day.
    var checkAppUpdates: Bool { didSet { save(checkAppUpdates, .checkAppUpdates) } }
    /// The Download button, menu item and Downloads page.
    var downloadsEnabled: Bool { didSet { save(downloadsEnabled, .downloadsEnabled) } }
    /// When Velvet becomes active with a YouTube link copied, offer to open it.
    var offerCopiedLinks: Bool { didSet { save(offerCopiedLinks, .offerCopiedLinks) } }

    // First run
    /// The welcome flow has been finished (or skipped as an older install).
    var hasSeenWelcome: Bool { didSet { save(hasSeenWelcome, .hasSeenWelcome) } }
    /// Velvet has never run on this Mac before (worked out at launch).
    let isFreshInstall: Bool

    static let defaultSponsorServer = "https://sponsor.ajay.app"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func get<T>(_ key: Key, _ fallback: T) -> T { defaults.object(forKey: key.name) as? T ?? fallback }

        startPage = Destination(rawValue: get(.startPage, "")) ?? .home
        appearance = AppearanceMode(rawValue: get(.appearance, "")) ?? .system
        searchSuggestions = get(.searchSuggestions, true)
        searchHistoryFromMyActivity = get(.searchHistoryFromMyActivity, true)
        showShortsShelf = get(.showShortsShelf, true)
        // Numbers are held to what the settings window offers: a stored value can be edited
        // by hand or come from a launch argument, and the grid and the player use it as it is.
        func positive<T: Comparable & Numeric>(_ key: Key, _ fallback: T) -> T { let v = get(key, fallback); return v > 0 ? v : fallback }
        shortsAfterRows = min(max(get(.shortsAfterRows, 3), 0), 10)
        videosPerRow = min(max(get(.videosPerRow, 3), 1), 8)
        videosPerRowSidebarHidden = min(max(get(.videosPerRowSidebarHidden, 4), 1), 8)
        hideWatched = get(.hideWatched, false)
        hideMembersOnly = get(.hideMembersOnly, false)
        hidePromotions = get(.hidePromotions, true)
        hideBreakingNews = get(.hideBreakingNews, false)

        quality = VideoQuality(rawValue: get(.quality, 1080)) ?? .p1080
        codec = VideoCodec(rawValue: get(.codec, "")) ?? .auto
        defaultSpeed = { let s = get(.defaultSpeed, 1.0); return s.isFinite && s > 0 ? s : 1.0 }()
        autoplay = get(.autoplay, true)
        hardwareDecoding = get(.hardwareDecoding, true)
        bufferMB = positive(.bufferMB, 150)
        prefetchOnHover = get(.prefetchOnHover, true)
        autoPictureInPicture = get(.autoPictureInPicture, true)
        pipOnScroll = get(.pipOnScroll, true)
        pipOnNavigate = get(.pipOnNavigate, true)
        pipStyle = PiPStyle(rawValue: get(.pipStyle, "")) ?? .floating
        autoCaptions = get(.autoCaptions, false)
        transcribeCaptions = get(.transcribeCaptions, false)
        queueAutoAdvance = get(.queueAutoAdvance, true)
        theaterMode = get(.theaterMode, false)
        audioDelayMs = min(max(get(.audioDelayMs, 0), -500), 1000)
        showDislikes = get(.showDislikes, true)
        hdr = get(.hdr, true)
        splitStreams = get(.splitStreams, true)
        hideAIChannels = get(.hideAIChannels, false)
        hideAILikely = get(.hideAILikely, false)
        seriesTracking = get(.seriesTracking, true)
        uploadAlerts = get(.uploadAlerts, true)
        notificationCheckMinutes = positive(.notificationCheckMinutes, 5)

        sponsorBlockEnabled = get(.sponsorBlockEnabled, true)
        var actions = Dictionary(uniqueKeysWithValues: SponsorCategory.allCases.map { ($0, $0.defaultAction) })
        if let data = defaults.data(forKey: Key.sponsorActions.name),
           let saved = try? JSONDecoder().decode([SponsorCategory: SponsorAction].self, from: data) {
            actions.merge(saved) { $1 }
        }
        sponsorActions = actions
        showSkipNotice = get(.showSkipNotice, true)
        sponsorBlockServer = get(.sponsorBlockServer, Self.defaultSponsorServer)

        deArrowTitles = get(.deArrowTitles, true)
        deArrowThumbnails = DeArrowThumbnailMode(rawValue: get(.deArrowThumbnails, "")) ?? .random
        deArrowOriginalOnHover = get(.deArrowOriginalOnHover, true)

        jsRuntime = JSRuntime(rawValue: get(.jsRuntime, "")) ?? .deno
        autoUpdateTools = get(.autoUpdateTools, true)
        checkAppUpdates = get(.checkAppUpdates, true)
        downloadsEnabled = get(.downloadsEnabled, true)
        offerCopiedLinks = get(.offerCopiedLinks, true)

        // Installs from before the welcome flow have run Velvet already: the tools' daily check
        // was recorded. They skip the flow.
        let ranBefore = defaults.object(forKey: "tools.lastUpdateCheck") != nil
        let welcomeKnown = defaults.object(forKey: Key.hasSeenWelcome.name) != nil
        isFreshInstall = !ranBefore && !welcomeKnown
        hasSeenWelcome = welcomeKnown ? get(.hasSeenWelcome, false) : ranBefore
        if isFreshInstall {
            // Remember the flow is unfinished, so quitting halfway brings it back. New users
            // turn upload alerts on themselves in the flow: asking macOS right at sign-in is pushy.
            save(false, .hasSeenWelcome)
            uploadAlerts = false
            save(false, .uploadAlerts)
        }
    }

    func sponsorAction(for category: SponsorCategory) -> SponsorAction {
        sponsorActions[category] ?? category.defaultAction
    }

    /// Restores every preference to its default.
    func resetAll() {
        for key in Key.allCases { defaults.removeObject(forKey: key.name) }
        // Not a preference: without it, a store with no other sign of earlier use looks like
        // a fresh install and the welcome flow comes back.
        save(hasSeenWelcome, .hasSeenWelcome)
        let fresh = Preferences(defaults: defaults)
        startPage = fresh.startPage; appearance = fresh.appearance; searchSuggestions = fresh.searchSuggestions; searchHistoryFromMyActivity = fresh.searchHistoryFromMyActivity
        showShortsShelf = fresh.showShortsShelf; shortsAfterRows = fresh.shortsAfterRows
        videosPerRow = fresh.videosPerRow; videosPerRowSidebarHidden = fresh.videosPerRowSidebarHidden; hideWatched = fresh.hideWatched; hideMembersOnly = fresh.hideMembersOnly; hidePromotions = fresh.hidePromotions; hideBreakingNews = fresh.hideBreakingNews
        quality = fresh.quality; codec = fresh.codec; defaultSpeed = fresh.defaultSpeed
        autoplay = fresh.autoplay; hardwareDecoding = fresh.hardwareDecoding
        bufferMB = fresh.bufferMB; prefetchOnHover = fresh.prefetchOnHover
        autoPictureInPicture = fresh.autoPictureInPicture; pipOnScroll = fresh.pipOnScroll
        autoCaptions = fresh.autoCaptions; transcribeCaptions = fresh.transcribeCaptions; queueAutoAdvance = fresh.queueAutoAdvance; theaterMode = fresh.theaterMode; audioDelayMs = fresh.audioDelayMs; showDislikes = fresh.showDislikes; hdr = fresh.hdr; splitStreams = fresh.splitStreams; hideAIChannels = fresh.hideAIChannels; hideAILikely = fresh.hideAILikely; seriesTracking = fresh.seriesTracking; uploadAlerts = fresh.uploadAlerts; notificationCheckMinutes = fresh.notificationCheckMinutes; pipOnNavigate = fresh.pipOnNavigate; pipStyle = fresh.pipStyle
        sponsorBlockEnabled = fresh.sponsorBlockEnabled; sponsorActions = fresh.sponsorActions
        showSkipNotice = fresh.showSkipNotice; sponsorBlockServer = fresh.sponsorBlockServer
        deArrowTitles = fresh.deArrowTitles; deArrowThumbnails = fresh.deArrowThumbnails
        deArrowOriginalOnHover = fresh.deArrowOriginalOnHover
        jsRuntime = fresh.jsRuntime; autoUpdateTools = fresh.autoUpdateTools; checkAppUpdates = fresh.checkAppUpdates; downloadsEnabled = fresh.downloadsEnabled; offerCopiedLinks = fresh.offerCopiedLinks
    }

    // MARK: Persistence

    private enum Key: CaseIterable {
        case startPage, appearance, searchSuggestions, searchHistoryFromMyActivity, showShortsShelf, shortsAfterRows, videosPerRow, videosPerRowSidebarHidden, hideWatched, hideMembersOnly, hidePromotions, hideBreakingNews
        case quality, codec, defaultSpeed, autoplay, hardwareDecoding, bufferMB, prefetchOnHover, autoPictureInPicture, pipOnScroll, autoCaptions, transcribeCaptions, pipOnNavigate, pipStyle, queueAutoAdvance
        case uploadAlerts, notificationCheckMinutes, theaterMode
        case audioDelayMs, showDislikes, hdr, splitStreams, hideAIChannels, hideAILikely, seriesTracking
        case sponsorBlockEnabled, sponsorActions, showSkipNotice, sponsorBlockServer
        case deArrowTitles, deArrowThumbnails, deArrowOriginalOnHover
        case jsRuntime, autoUpdateTools, checkAppUpdates, hasSeenWelcome, downloadsEnabled, offerCopiedLinks

        var name: String { "settings.\(self)" }
    }

    private func save(_ value: Any, _ key: Key) { defaults.set(value, forKey: key.name) }

    private func saveCodable(_ value: some Encodable, _ key: Key) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key.name)
    }
}

enum PiPStyle: String, CaseIterable, Identifiable {
    /// Velvet's own floating window: instant, with a seek bar.
    case floating
    /// macOS's Picture in Picture window.
    case system
    var id: String { rawValue }
    var label: String { self == .floating ? "Velvet floating window" : "macOS Picture in Picture" }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// Sets it app-wide (all windows, menus and popovers), which SwiftUI's preferredColorScheme
    /// doesn't reliably undo when going back to System.
    func apply() {
        NSApp?.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
