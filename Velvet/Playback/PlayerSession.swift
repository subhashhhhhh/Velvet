import Foundation
import AppKit
import OSLog

/// One opened video: resolves streams, owns the mpv player, and applies preferences.
@Observable
final class PlayerSession: Identifiable {
    enum Phase: Equatable {
        case resolving, ready, failed(String)
    }

    let id = UUID()
    let video: Video
    let player: MPVPlayer
    let sponsor: SponsorSkipper
    let page: WatchPageModel
    /// Reports viewing to YouTube (history, progress); nil when signed out.
    @ObservationIgnored private let tracker: WatchTracker?
    private(set) var phase: Phase = .resolving
    private(set) var info: StreamInfo?
    private(set) var selection: StreamInfo.Selection?
    /// Where playback begins (e.g. resuming from history).
    var startPosition: Double = 0
    /// Set when we auto-resumed, so the player can offer "Start Over".
    var resumedFrom: Double?
    @ObservationIgnored private let progress: WatchProgressStore
    /// The quality the user picked for this video (defaults to the preference).
    private(set) var quality: VideoQuality

    @ObservationIgnored private let resolver: StreamResolver
    @ObservationIgnored private let prefs: Preferences
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "com.subhash.Velvet", category: "Player")

    init(video: Video, resolver: StreamResolver, preferences: Preferences, client: InnerTubeClient,
         session: YouTubeSession?, progress: WatchProgressStore, isSignedIn: @escaping () -> Bool) {
        self.video = video
        self.progress = progress
        self.tracker = session.map { WatchTracker(videoId: video.id, client: client, session: $0) }
        self.page = WatchPageModel(videoId: video.id, client: client, isSignedIn: isSignedIn)
        self.resolver = resolver
        self.prefs = preferences
        self.quality = preferences.quality
        self.player = MPVPlayer(options: .init(
            hardwareDecoding: preferences.hardwareDecoding,
            bufferMB: preferences.bufferMB,
            speed: video.kind == .short ? 1 : preferences.defaultSpeed,
            loop: video.kind == .short,
            audioDelay: Double(preferences.audioDelayMs) / 1000,
            hdr: preferences.hdr
        ))
        let player = self.player
        self.sponsor = SponsorSkipper(
            actions: { [preferences] in preferences.sponsorAction(for: $0) },
            showNotice: preferences.showSkipNotice,
            seek: { [weak player] in player?.seek(to: $0) }
        )
        let sponsor = self.sponsor
        let tracker = self.tracker
        var lastSaved = 0.0
        player.onTimeChange = { [weak self, weak sponsor, weak player] t in
            sponsor?.timeChanged(t)
            tracker?.timeChanged(t, isPlaying: !(player?.isPaused ?? true))
            if abs(t - lastSaved) >= 15 { lastSaved = t; self?.saveProgress() }
        }
        player.onPauseChange = { [weak self, weak player] paused in
            if paused { self?.noteLivePause() }
            guard paused, let t = player?.position else { return }
            tracker?.flush(at: t)
            self?.saveProgress()
        }
        player.onLoadFailure = { [weak self] message in self?.recoverFromLoadFailure(message) }
        player.onSeekRefused = { [weak self] position in
            // Not a reason for an error screen: what plays can go on.
            guard let self, self.canGetFreshLinks else { return }
            self.recoverFromLoadFailure("a request inside the video was refused", at: position)
        }
        player.onAudioMissing = { [weak self] in self?.recoverFromMissingAudio() }
        player.onStall = { [weak self] mbps in self?.stalled(downloadMbps: mbps) }
    }

    /// A downloaded copy's streams (local files), if there is one: played instead of resolving.
    @ObservationIgnored var localStreams: ((String) -> StreamInfo?)?

    func start() {
        loadTask?.cancel()
        phase = .resolving
        loadSponsorSegments()
        Task { [page] in await page.load() }
        tracker?.prepare()
        loadTask = Task {
            let start = ContinuousClock.now
            do {
                let local = localStreams?(video.id)
                if local != nil { log.info("Playing the downloaded copy of \(self.video.id, privacy: .public)") }
                let info: StreamInfo
                if let local { info = local } else { info = try await resolver.resolve(video.id, isLive: video.kind == .live) }
                try Task.checkCancellation()
                self.info = info
                log.info("Streams ready for \(self.video.id, privacy: .public) after \(ContinuousClock.now - start, privacy: .public)")
                try await play(info, at: startPosition, autoplay: prefs.autoplay)
            } catch is CancellationError {
            } catch {
                restriction = error as? PlaybackRestriction
                phase = .failed(error.localizedDescription)
                player.fail(error.localizedDescription)
            }
        }
    }

    /// Switches quality, keeping the playback position.
    /// Picked in the player's quality menu: the automatic step-down leaves it alone.
    @ObservationIgnored private var qualityChosenByUser = false
    @ObservationIgnored private var recentStalls: [Date] = []
    /// Called after the quality drops because the connection can't keep up (for a notice).
    @ObservationIgnored var onQualityLowered: ((String) -> Void)?

    /// From the quality menu.
    func chooseQuality(_ q: VideoQuality) {
        qualityChosenByUser = true
        setQuality(q)
    }

    /// Like YouTube's player: when playback keeps stalling (3 times in 20 s) because the
    /// download is slower than the stream, drop one quality step. A quality picked by hand
    /// for this video is kept.
    private func stalled(downloadMbps: Double) {
        let now = Date()
        recentStalls = recentStalls.filter { now.timeIntervalSince($0) < 20 } + [now]
        guard recentStalls.count >= 3, !qualityChosenByUser, !isLive,
              let current = selection?.video, let tier = current.tier, tier > 480,
              downloadMbps > 0, downloadMbps * 1000 < (current.bitrate ?? .infinity) else { return }
        guard let lower = availableQualities.filter({ $0 != .auto && $0.rawValue < tier }).max(by: { $0.rawValue < $1.rawValue }) else { return }
        recentStalls = []
        log.info("Lowering quality \(tier)p → \(lower.rawValue)p: downloading at \(downloadMbps, format: .fixed(precision: 1)) Mbit/s for a \(Int((current.bitrate ?? 0) / 1000)) Mbit/s stream")
        setQuality(lower)
        onQualityLowered?(lower.label)
    }

    func setQuality(_ q: VideoQuality) {
        guard q != quality, let info else { quality = q; return }
        quality = q
        failedLoads = 0 // new links to try, so a refused one gets its retries again
        let (position, playing) = (player.position, !player.isPaused)
        loadTask?.cancel()
        loadTask = Task { try? await play(info, at: position, autoplay: playing) }
    }

    /// Why YouTube won't play this video for us (members-only, private, …), when that's the failure.
    private(set) var restriction: PlaybackRestriction?

    // MARK: Chapters

    var chapters: [Chapter] { info?.chapters ?? [] }

    func chapter(at time: Double) -> Chapter? {
        chapters.last { $0.start <= time + 0.25 }
    }

    // MARK: Captions

    var captionTracks: [CaptionTrack] { (info?.captions ?? []) + [transcribedTrack].compactMap(\.self) }

    /// Captions made on this Mac, if the setting is on and the video's audio allows it.
    private var transcribedTrack: CaptionTrack? {
        guard prefs.transcribeCaptions, let info, let audio = CaptionTranscriber.audio(in: info) else { return nil }
        return CaptionTrack(id: "transcribed", languageCode: audio.language ?? "und", label: "Made on this Mac",
                            url: audio.url, isAutoGenerated: true, isTranscribed: true)
    }
    private(set) var selectedCaption: CaptionTrack?
    @ObservationIgnored private var captionTask: Task<Void, Never>?

    /// Called when the chosen captions can't be loaded (for a notice).
    @ObservationIgnored var onCaptionsFailed: ((String) -> Void)?

    func selectCaption(_ track: CaptionTrack?) {
        captionTask?.cancel()
        showTask?.cancel()
        selectedCaption = track
        guard let track else { player.hideCaptions(); return }
        if track.isTranscribed { transcribe(track); return }
        let videoId = video.id
        captionTask = Task {
            do {
                let file = try await CaptionLoader.localFile(for: track, videoId: videoId)
                guard !Task.isCancelled, selectedCaption == track else { return }
                show(file, for: track)
            } catch {
                log.error("Captions failed: \(error.localizedDescription, privacy: .public)")
                // Nil or another track: the viewer moved on, so the failure no longer matters.
                guard !Task.isCancelled, selectedCaption == track else { return }
                if let transcribedTrack { selectCaption(transcribedTrack); return }
                selectedCaption = nil
                onCaptionsFailed?((error as? CaptionError)?.localizedDescription ?? "Couldn't load the captions.")
            }
        }
    }

    /// mpv only takes captions once a video is open, so wait for that (a quality change loads it again).
    private func show(_ file: URL, for track: CaptionTrack) {
        showTask?.cancel()
        showTask = Task {
            while player.isLoading, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
            guard !Task.isCancelled, selectedCaption?.id == track.id else { return }
            player.showCaptions(file: file, title: track.label, language: track.languageCode)
        }
    }
    @ObservationIgnored private var showTask: Task<Void, Never>?

    private func transcribe(_ track: CaptionTrack) {
        guard let info, let transcriber = CaptionTranscriber(info: info) else { selectedCaption = nil; return }
        player.hideCaptions()
        captionTask = Task {
            do {
                try await transcriber.run(position: { [weak self] in self?.player.position ?? 0 }) { [weak self] file in
                    self?.show(file, for: track)
                }
            } catch {
                guard !Task.isCancelled, selectedCaption?.isTranscribed == true else { return }
                log.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
                selectedCaption = nil
                player.hideCaptions()
                onCaptionsFailed?((error as? TypeWhisper.Failure)?.localizedDescription ?? "Couldn't make captions for this video.")
            }
        }
    }

    /// C key: last-used / best track on, or off.
    func toggleCaptions() {
        selectCaption(selectedCaption == nil ? preferredCaption() ?? captionTracks.first : nil)
    }

    /// A manual track in the user's language, else the auto track if the video is in their language.
    private func preferredCaption() -> CaptionTrack? {
        let lang = Locale.current.language.languageCode?.identifier ?? "en"
        return captionTracks.first { !$0.isAutoGenerated && $0.languageCode.hasPrefix(lang) }
            ?? captionTracks.first { $0.isAutoGenerated && $0.id.hasSuffix("-orig") && $0.languageCode.hasPrefix(lang) }
            ?? (info?.captions.isEmpty == true ? transcribedTrack : nil)
    }

    /// Live according to the stream itself (cards don't always know).
    var isLive: Bool { info?.isLive ?? (video.kind == .live) }

    /// Set once the viewer pauses a live stream: playback is then behind the live edge.
    private(set) var isBehindLive = false

    /// Reloads the live stream at its current edge.
    func goLive() {
        guard isLive, let selection else { return }
        isBehindLive = false
        player.load(selection, startAt: 0, autoplay: true)
    }

    func noteLivePause() { if isLive { isBehindLive = true } }

    /// Set when the second client had no link for a video (see `splitSelection`).
    private static var skipSecondLinkUntil = Date.distantPast

    /// The selection with its video served by SplitStreamServer from this client's link and
    /// the embedded player's (waits up to 6 s for that one; nil to play as usual).
    private func splitSelection(_ s: StreamInfo.Selection) async -> StreamInfo.Selection? {
        guard let length = s.video.contentLength, Date() >= Self.skipSecondLinkUntil else { return nil }
        let resolver = resolver
        let videoId = video.id
        let mirror = await withTaskGroup(of: StreamInfo?.self) { group -> StreamInfo? in
            group.addTask { await resolver.mirror(videoId) }
            group.addTask { try? await Task.sleep(for: .seconds(6)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let twin = mirror?.formats.first(where: { $0.id == s.video.id }) else {
            guard !Task.isCancelled else { return nil } // the viewer left; this says nothing about the link
            // The answer took 3–6 s, and playback waited for it. YouTube often gives the second
            // client no separate streams at all, so don't make the next videos wait too.
            Self.skipSecondLinkUntil = Date().addingTimeInterval(60 * 60)
            log.info("No second link for format \(s.video.id, privacy: .public); playing from one")
            return nil
        }
        let sources = [SplitStreamServer.Source(url: s.video.url, headers: s.video.httpHeaders),
                       SplitStreamServer.Source(url: twin.url, headers: twin.httpHeaders)]
        guard let local = SplitStreamServer.shared.url(for: sources, length: length,
                                                       contentType: s.video.ext == "mp4" ? "video/mp4" : "video/webm") else { return nil }
        var v = s.video
        v.url = local
        v.httpHeaders = [:]
        log.info("Downloading format \(s.video.id, privacy: .public) from two links")
        return StreamInfo.Selection(video: v, audio: s.audio)
    }

    /// Qualities this video actually offers.
    var availableQualities: [VideoQuality] {
        let heights = Set(info?.formats.filter(\.hasVideo).compactMap(\.tier) ?? [])
        return VideoQuality.allCases.filter { q in q == .auto || heights.contains(q.rawValue) }
    }

    func retry() {
        failedLoads = 0
        Task { await resolver.invalidate(video.id) }
        start()
    }

    @ObservationIgnored private var failedLoads = 0

    /// YouTube refused the links (HTTP 403), at the start or at a seek. mpv has already tried
    /// again, and refused links mostly stay refused, so get fresh ones; twice before an error.
    private func recoverFromLoadFailure(_ message: String, at position: Double? = nil) {
        guard info != nil else { return }
        // Failures long ago were recovered from.
        if Date().timeIntervalSince(lastFailure) > 60 { failedLoads = 0 }
        lastFailure = Date()
        failedLoads += 1
        log.error("Load failed (attempt \(self.failedLoads)): \(message, privacy: .public)")
        guard failedLoads <= 2 else {
            phase = .failed("YouTube refused the stream (\(message)). Try again in a moment.")
            player.fail(message)
            return
        }
        let position = position ?? player.position
        let again = failedLoads > 1
        loadTask?.cancel()
        loadTask = Task {
            do {
                if again { try await Task.sleep(for: .seconds(1.5)) }
                await resolver.invalidate(video.id)
                try Task.checkCancellation()
                phase = .resolving
                let fresh = try await resolver.resolve(video.id, isLive: video.kind == .live)
                try Task.checkCancellation()
                self.info = fresh
                try await play(fresh, at: position, autoplay: true)
            } catch is CancellationError {
            } catch {
                restriction = error as? PlaybackRestriction
                phase = .failed(error.localizedDescription)
            }
        }
    }

    @ObservationIgnored private var lastFailure = Date.distantPast
    private var canGetFreshLinks: Bool { failedLoads < 2 || Date().timeIntervalSince(lastFailure) > 60 }

    /// The video opened without its sound. Load it again with fresh links; if those are refused
    /// too, let the video play without sound.
    private func recoverFromMissingAudio() {
        guard canGetFreshLinks else {
            log.error("The audio link was refused every time; playing without sound")
            onAudioFailed?()
            return
        }
        recoverFromLoadFailure("the audio link was refused")
    }

    /// Called when the video plays without sound because its audio can't be loaded (for a notice).
    @ObservationIgnored var onAudioFailed: (() -> Void)?

    // MARK: Suspend (a Short opened from this video's page)

    @ObservationIgnored private var playOnResume = false

    /// Pauses for the Shorts opened from this video's page. The stream stays loaded (about
    /// 40 MB of buffers, measured) so Back continues instantly instead of rebuffering.
    func suspend() {
        playOnResume = !player.isPaused
        player.pause()
        tracker?.flush(at: player.position, state: "paused")
        saveProgress()
    }

    /// Continues where `suspend()` left off.
    func resume() {
        if playOnResume { player.play() }
        playOnResume = false
    }

    func close() {
        page.stopLiveChat()
        tracker?.flush(at: player.position, state: "paused")
        saveProgress()
        loadTask?.cancel()
        captionTask?.cancel()
        showTask?.cancel()
        player.stop()
    }

    /// Tallest useful video height for the largest connected screen: a 16:9 video fit to the
    /// screen's pixel width (e.g. 2880×1800 → 1620, so 1440p is the most worth decoding).
    static func displayHeightLimit() -> Int {
        let screens = NSScreen.screens.map { CGSize(width: $0.frame.width * $0.backingScaleFactor,
                                                    height: $0.frame.height * $0.backingScaleFactor) }
        guard let biggest = screens.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return 1440 }
        return Int(min(biggest.height, biggest.width * 9 / 16))
    }

    /// Remembers the position locally (live streams have no meaningful position).
    func saveProgress() {
        guard video.kind != .live, player.duration > 0, player.position > 0 else { return }
        progress.record(video.id, position: player.position, duration: player.duration)
    }

    /// Restart from the beginning after an automatic resume.
    func startOver() {
        resumedFrom = nil
        player.seek(to: 0)
        player.play()
    }

    /// Runs alongside stream resolution so it never delays playback.
    private func loadSponsorSegments() {
        guard prefs.sponsorBlockEnabled, video.kind == .video || video.kind == .short else { return }
        let categories = SponsorCategory.allCases.filter { prefs.sponsorAction(for: $0) != .ignore }
        let server = prefs.sponsorBlockServer
        let id = video.id
        Task {
            do {
                let segments = try await SponsorBlockAPI.segments(for: id, categories: categories, server: server)
                sponsor.setSegments(segments)
                if !segments.isEmpty { log.info("SponsorBlock: \(segments.count) segment(s) for \(id, privacy: .public)") }
            } catch {
                log.error("SponsorBlock failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func play(_ info: StreamInfo, at time: Double, autoplay: Bool) async throws {
        guard var selection = info.select(quality: quality, codec: prefs.codec, displayLimit: Self.displayHeightLimit()) else {
            phase = .failed("No playable stream was found for this video.")
            return
        }
        // High-bitrate video (1440p HDR, 4K): download it from two clients' links at once.
        if prefs.splitStreams, !info.isLive, !selection.video.url.isFileURL, (selection.video.bitrate ?? 0) > 10_000,
           let split = await splitSelection(selection) {
            selection = split
        }
        try Task.checkCancellation()
        self.selection = selection
        // Fresh links 403 until YouTube's embargo passes (usually ~4s after extraction).
        // Hover prefetch and the cache normally put us past it already.
        if let ready = selection.availableAt, ready > .now {
            let wait = ready.timeIntervalSinceNow + 0.25
            log.info("Waiting \(wait, format: .fixed(precision: 1), privacy: .public)s for YouTube's stream embargo")
            try await Task.sleep(for: .seconds(wait))
        }
        log.info("Starting at \(time, format: .fixed(precision: 1), privacy: .public)s\(self.resumedFrom != nil ? " (resumed)" : "", privacy: .public)")
        log.info("Playing \(selection.video.id, privacy: .public) \(selection.video.resolutionLabel, privacy: .public) \(selection.video.vcodec ?? "", privacy: .public) + \(selection.audio?.id ?? "muxed", privacy: .public)")
        player.load(selection, startAt: time, autoplay: autoplay)
        phase = .ready
        log.debug("Captions: \(info.captions.map(\.id), privacy: .public)")
        // Re-apply captions after a (re)load; first load honours the auto-captions preference.
        if let current = selectedCaption {
            selectCaption(current)
        } else if prefs.autoCaptions, !isLive, let track = preferredCaption() {
            selectCaption(track)
        }
    }
}
