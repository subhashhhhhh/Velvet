import Foundation
import OSLog

/// A paginated list of videos from any InnerTube surface (home, search, …).
@Observable
final class FeedModel {
    enum Source: Hashable, Sendable {
        case browse(String, params: String? = nil)
        case search(String)
    }

    let source: Source
    private(set) var videos: [Video] = []
    private(set) var shorts: [Video] = []
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var hasLoaded = false
    var canLoadMore: Bool { continuation != nil }
    /// Topic chips above the home feed ("All", "Music", "Formula 1", …). Empty elsewhere.
    private(set) var chips: [FeedChip] = []
    private(set) var selectedChip: FeedChip?

    /// Read at each load, so a settings change applies on the next refresh.
    @ObservationIgnored var hidesPromotions: () -> Bool = { false }
    @ObservationIgnored var hidesNews: () -> Bool = { false }

    private var continuation: String?
    private var seen = Set<String>()
    private let client: InnerTubeClient
    private let log = Logger(subsystem: "com.subhash.Velvet", category: "Feed")

    init(source: Source, client: InnerTubeClient) {
        self.source = source
        self.client = client
    }

    /// Starts the first load in its own task: a view's `.task` being cancelled (SwiftUI
    /// re-creating the view) must not cancel the load or leave the model marked as loaded.
    func loadIfNeeded() async {
        guard !hasLoaded, !isLoading else { return }
        await Task { await self.reload() }.value
        #if DEBUG
        // `-VelvetChip N`: select the Nth topic chip after the first load.
        let n = UserDefaults.standard.integer(forKey: "VelvetChip")
        if n > 0, n < chips.count {
            log.info("Test: selecting chip \(self.chips[n].title, privacy: .public)")
            await select(chips[n])
            let first = videos.first?.id
            log.info("Test: chip feed has \(self.videos.count) videos")
            await select(nil)
            log.info("Test: back to All, \(self.videos.count) videos")
            await select(chips[n])
            log.info("Test: chip again, same feed: \(self.videos.first?.id == first)")
        }
        #endif
    }

    /// The Home refresh button: new videos in place of the ones just shown. YouTube answers a
    /// quick second request with nearly the same first page (it doesn't know what Velvet
    /// showed), but the pages after it are full of other recommendations.
    func refresh() async {
        guard !isLoading else { return }
        shown.startOver()
        await reload()
    }

    /// A card came on screen.
    func noteShown(_ video: Video) { shown.note(video.id) }

    #if DEBUG
    /// Videos in the feed that an earlier one already showed on screen.
    var debugRepeats: Int { videos.filter { shown.wasRecent($0.id) }.count }
    #endif

    @ObservationIgnored private var shown = ShownVideos()
    /// Skipped because they were just shown; used if the feed runs out of others.
    @ObservationIgnored private var heldBack: [Video] = []

    /// Explicit refresh (button / ⌘R): refetches the topic on screen. Refreshing "All" also
    /// refreshes the topic list, so every cached topic is dropped too.
    func reload() async {
        guard !isLoading else { return }
        if shownChip == nil { topicCache.removeAll() } else { topicCache[shownChip!.id] = nil }
        await fetchFresh()
    }

    private func fetchFresh() async {
        videos = []; shorts = []; seen = []; heldBack = []; continuation = nil
        await load(continuation: shownChip?.token, wanting: 16)
        hasLoaded = true
    }

    /// Shows one topic (nil = "All"). Each topic's feed is fetched once and kept until an
    /// explicit refresh, so flipping between topics is instant and doesn't reshuffle them.
    func select(_ chip: FeedChip?) async {
        let chip = chip?.token == nil ? nil : chip
        guard chip != selectedChip else { return }
        selectedChip = chip
        chipTask?.cancel()
        chipTask = Task {
            while isLoading { try? await Task.sleep(for: .milliseconds(50)) }
            guard !Task.isCancelled, selectedChip == chip, shownChip != chip else { return }
            topicCache[shownChip?.id ?? ""] = TopicFeed(videos: videos, shorts: shorts, seen: seen, heldBack: heldBack, continuation: continuation)
            shownChip = chip
            if let cached = topicCache[chip?.id ?? ""] {
                videos = cached.videos; shorts = cached.shorts; seen = cached.seen; heldBack = cached.heldBack; continuation = cached.continuation
                error = nil
            } else {
                await fetchFresh()
            }
        }
        await chipTask?.value
    }

    /// The topic whose videos are in `videos` (lags `selectedChip` while a switch is pending).
    @ObservationIgnored private var shownChip: FeedChip?
    @ObservationIgnored private var topicCache: [String: TopicFeed] = [:]
    @ObservationIgnored private var chipTask: Task<Void, Never>?

    private struct TopicFeed {
        let videos: [Video]
        let shorts: [Video]
        let seen: Set<String>
        let heldBack: [Video]
        let continuation: String?
    }

    func loadMore() async {
        guard let token = continuation, !isLoading else { return }
        await load(continuation: token)
    }

    /// Loads the next page, or several (at most 5) while they hold mostly videos that were just
    /// shown: until `wanting` others arrived.
    private func load(continuation token: String?, wanting: Int = 1) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            var token = token, added = 0, pages = 0
            repeat {
                let page = try await Self.fetch(source, continuation: token, client: client, hidingPromotions: hidesPromotions(), hidingNews: hidesNews())
                if token == nil, !page.chips.isEmpty { chips = page.chips }
                for v in page.videos where seen.insert(v.id).inserted {
                    if v.kind == .short { shorts.append(v) } else if shown.wasRecent(v.id) { heldBack.append(v) } else { videos.append(v); added += 1 }
                }
                continuation = page.continuation
                token = page.continuation
                pages += 1
            } while !shown.isEmpty && added < wanting && token != nil && pages < 5
            if added == 0 || continuation == nil {
                videos += heldBack
                heldBack = []
            }
            MemoryRelief.soon()
        } catch {
            log.error("Feed load failed: \(error.localizedDescription, privacy: .public)")
            self.error = error.localizedDescription
        }
    }

    private struct Page: Sendable {
        let videos: [Video]
        let continuation: String?
        var chips: [FeedChip] = []
    }

    /// Network + parsing, off the main actor.
    @concurrent
    private static func fetch(_ source: Source, continuation token: String?, client: InnerTubeClient,
                              hidingPromotions: Bool, hidingNews: Bool) async throws -> Page {
        let json: JSON
        switch (source, token) {
        case (.browse(let id, let params), nil): json = try await client.browse(id, params: params)
        case (.browse, let token?): json = try await client.browse(continuation: token)
        case (.search(let q), nil): json = try await client.search(q)
        case (.search, let token?): json = try await client.search(continuation: token)
        }
        // The feed's own "load more" token sits after its items, so take the last one.
        return Page(videos: VideoParser.videos(in: json, skipping: hidingPromotions ? VideoParser.promotionKeys : [], skippingNews: hidingNews), continuation: VideoParser.continuations(in: json).last,
                    chips: token == nil ? FeedChip.chips(in: json) : [])
    }
}

/// Which videos the last few refreshes showed.
nonisolated struct ShownVideos {
    /// Older ones may come back: a feed has only so many good recommendations.
    static let refreshes = 3
    private var now: Set<String> = []
    private var before: [Set<String>] = []

    var isEmpty: Bool { before.allSatisfy(\.isEmpty) }
    mutating func note(_ id: String) { now.insert(id) }
    /// True if a feed before the current one showed it.
    func wasRecent(_ id: String) -> Bool { before.contains { $0.contains(id) } }

    /// The feed is about to be replaced.
    mutating func startOver() {
        before = Array(([now] + before).prefix(Self.refreshes))
        now = []
    }
}

nonisolated struct FeedChip: Hashable, Sendable, Identifiable {
    var id: String { title }
    let title: String
    /// Continuation that loads this topic's feed; nil for "All".
    let token: String?

    static func chips(in json: JSON) -> [FeedChip] {
        guard let bar = json.first("feedFilterChipBarRenderer") else { return [] }
        return bar.all("chipCloudChipRenderer").compactMap { c in
            guard let title = c["text"].text, !title.isEmpty else { return nil }
            return FeedChip(title: title, token: c["navigationEndpoint"].first("token")?.string)
        }
    }
}
