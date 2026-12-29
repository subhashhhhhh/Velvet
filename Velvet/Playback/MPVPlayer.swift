import Foundation
import AppKit
import QuartzCore
import Libmpv
import OSLog

/// mpv's output layer.
///
/// Two things here work around how mpv, libplacebo and MoltenVK share the layer:
///
/// - MoltenVK briefly sets a 1×1 drawable to force presentation, which flickers
///   (mpv-player/mpv#13651); that size is ignored.
/// - A change of render size must reach mpv and the swapchain at the same moment. The
///   swapchain always takes the layer's bounds (in pixels), at the next frame. mpv's own idea
///   of the output size changes only when it reconfigures, and it then reads `drawableSize`.
///   Changing the bounds first showed a frame or two drawn for the old size in a buffer of
///   the new one: the picture jumped to a corner, or was cut off, each time the player went
///   to full screen or PiP. So a new size waits in `pending`, and it is applied to the layer
///   from inside mpv's read of `drawableSize`, on mpv's thread, just before mpv uses it.
nonisolated final class MPVMetalLayer: CAMetalLayer, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: CGSize?
    /// Called (on any thread) after a requested render size has been applied.
    var onRenderSizeApplied: (@Sendable () -> Void)?

    override var drawableSize: CGSize {
        get {
            if !Thread.isMainThread, let size = takePendingIfMPVAsks() {
                apply(size)
                return size
            }
            return super.drawableSize
        }
        set {
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 { super.drawableSize = newValue }
        }
    }

    /// Asks for `size` (pixels) at mpv's next reconfigure. The caller then makes mpv reconfigure.
    func requestRenderSize(_ size: CGSize) {
        lock.lock(); pending = size; requestedAt = CACurrentMediaTime(); lock.unlock()
    }
    private var requestedAt: CFTimeInterval = 0
    /// How long the last requested size waited for mpv, in seconds (for the debug log).
    private(set) var lastWait: CFTimeInterval = 0

    /// The size that waits for mpv, if any.
    var pendingRenderSize: CGSize? {
        lock.lock(); defer { lock.unlock() }
        return pending
    }

    /// Applies a size that mpv never picked up (it did not reconfigure). True if there was one.
    @discardableResult
    func applyPendingRenderSize() -> Bool {
        lock.lock(); let size = pending; pending = nil; lock.unlock()
        guard let size else { return false }
        apply(size)
        return true
    }

    /// The pending size, when this read of `drawableSize` comes from mpv itself (its MoltenVK
    /// context, at a reconfigure). MoltenVK also reads it, for each frame; those reads must
    /// keep the old size. mpv and MoltenVK are both linked into this binary, so the reads are
    /// told apart by the function that made them. If its name is ever stripped from the
    /// binary this finds nothing, and the size is applied late by `applyPendingRenderSize`.
    private func takePendingIfMPVAsks() -> CGSize? {
        lock.lock(); defer { lock.unlock() }
        guard let size = pending else { return nil }
        for address in Thread.callStackReturnAddresses.prefix(6) {
            var info = Dl_info()
            guard dladdr(UnsafeRawPointer(bitPattern: address.uintValue), &info) != 0, let name = info.dli_sname else { continue }
            if strcmp(name, "moltenvk_reconfig") == 0 { pending = nil; return size }
        }
        return nil
    }

    /// Gives the layer `size` pixels without moving it on screen: the bounds change and the
    /// transform changes the other way. A frame of the old size, still showing until mpv draws
    /// the next one, is stretched over the same rectangle (`contentsGravity` is `resize`).
    private func apply(_ size: CGSize) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let old = bounds.size
        let fit = affineTransform().a
        let points = CGSize(width: size.width / contentsScale, height: size.height / contentsScale)
        bounds = CGRect(origin: .zero, size: points)
        if old.width > 0, points.width > 0 {
            let scale = old.width * fit / points.width
            setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        }
        super.drawableSize = size
        CATransaction.commit()
        if !Thread.isMainThread { CATransaction.flush() }
        lastWait = CACurrentMediaTime() - requestedAt
        #if DEBUG
        Logger(subsystem: "com.subhash.Velvet", category: "Player")
            .debug("Render size \(Int(size.width))×\(Int(size.height)) taken by mpv after \(Int(self.lastWait * 1000)) ms")
        #endif
        onRenderSizeApplied?()
    }
}

/// Owns the mpv handle and its event loop. All mpv calls happen on `queue` or are thread-safe C API calls.
private nonisolated final class MPVCore: @unchecked Sendable {
    private(set) var handle: OpaquePointer?
    let queue = DispatchQueue(label: "com.subhash.Velvet.mpv", qos: .userInitiated)
    private let log = Logger(subsystem: "com.subhash.Velvet", category: "mpv")
    /// Called on `queue` with (property name, value).
    var onProperty: ((String, PropertyValue) -> Void)?
    var onEvent: ((mpv_event_id) -> Void)?
    /// Called on `queue` when a file stops; `failed` means mpv couldn't open or play it.
    var onEndFile: ((_ failed: Bool, _ message: String?) -> Void)?

    enum PropertyValue: Sendable {
        case flag(Bool), double(Double), string(String), none
    }

    init?(layer: CAMetalLayer, options: [(String, String)]) {
        guard let mpv = mpv_create() else { return nil }
        handle = mpv

        var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &wid)
        for (k, v) in options { check(mpv_set_option_string(mpv, k, v), "option \(k)=\(v)") }
        #if DEBUG
        // `-VelvetMPVLog v`: mpv's own log at this level (e.g. to see which audio output it opens).
        mpv_request_log_messages(mpv, UserDefaults.standard.string(forKey: "VelvetMPVLog") ?? "warn")
        #endif

        guard mpv_initialize(mpv) >= 0 else {
            mpv_terminate_destroy(mpv)
            handle = nil
            return nil
        }

        // Unretained is safe: shutdown() clears the callback before the core can be freed.
        mpv_set_wakeup_callback(mpv, { ctx in
            guard let ctx else { return }
            let core = Unmanaged<MPVCore>.fromOpaque(ctx).takeUnretainedValue()
            core.queue.async { core.drainEvents() }
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    /// Reads a number property now (thread-safe C API).
    func double(_ name: String) -> Double? {
        guard let handle else { return nil }
        var v = 0.0
        return mpv_get_property(handle, name, MPV_FORMAT_DOUBLE, &v) >= 0 ? v : nil
    }

    #if DEBUG
    /// Reads a property as text now (thread-safe C API).
    func string(_ name: String) -> String? {
        guard let handle, let value = mpv_get_property_string(handle, name) else { return nil }
        defer { mpv_free(value) }
        return String(cString: value)
    }
    #endif

    func observe(_ name: String, _ format: mpv_format) {
        guard let handle else { return }
        mpv_observe_property(handle, 0, name, format)
    }

    func command(_ args: [String]) {
        queue.async { [self] in
            guard let handle else { return }
            var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
            defer { for p in cargs where p != nil { free(UnsafeMutablePointer(mutating: p!)) } }
            check(mpv_command(handle, &cargs), "command \(args.first ?? "")")
        }
    }

    func set(_ name: String, _ value: String) {
        queue.async { [self] in
            guard let handle else { return }
            check(mpv_set_property_string(handle, name, value), "set \(name)")
        }
    }

    func setFlag(_ name: String, _ value: Bool) {
        queue.async { [self] in
            guard let handle else { return }
            var flag: Int32 = value ? 1 : 0
            check(mpv_set_property(handle, name, MPV_FORMAT_FLAG, &flag), "set \(name)")
        }
    }

    func setDouble(_ name: String, _ value: Double) {
        queue.async { [self] in
            guard let handle else { return }
            var v = value
            check(mpv_set_property(handle, name, MPV_FORMAT_DOUBLE, &v), "set \(name)")
        }
    }

    /// The current video frame as an image (mpv `screenshot-raw video`), or nil.
    func snapshot() -> CGImage? {
        queue.sync { () -> CGImage? in
            guard let handle else { return nil }
            let words: [String] = ["screenshot-raw", "video"]
            var cargs: [UnsafePointer<CChar>?] = words.map { UnsafePointer(strdup($0)) } + [nil]
            defer { for p in cargs where p != nil { free(UnsafeMutablePointer(mutating: p!)) } }
            var result = mpv_node()
            guard mpv_command_ret(handle, &cargs, &result) >= 0 else { return nil }
            defer { mpv_free_node_contents(&result) }
            guard result.format == MPV_FORMAT_NODE_MAP, let list = result.u.list?.pointee else { return nil }

            var w = 0, h = 0, stride = 0
            var bytes: Data?
            for i in 0..<Int(list.num) {
                guard let key = list.keys?[i] else { continue }
                let value = list.values[i]
                switch String(cString: key) {
                case "w": w = Int(value.u.int64)
                case "h": h = Int(value.u.int64)
                case "stride": stride = Int(value.u.int64)
                case "data":
                    if value.format == MPV_FORMAT_BYTE_ARRAY, let ba = value.u.ba?.pointee, let ptr = ba.data {
                        bytes = Data(bytes: ptr, count: Int(ba.size))
                    }
                default: break
                }
            }
            // "bgr0": 8-bit B,G,R,unused — little-endian 32-bit with the alpha byte skipped.
            guard w > 0, h > 0, stride > 0, let bytes, let provider = CGDataProvider(data: bytes as CFData) else { return nil }
            return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                           space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// Stops callbacks and destroys mpv. Blocks until the event queue is idle.
    func shutdown() {
        queue.sync {
            guard let handle else { return }
            mpv_set_wakeup_callback(handle, nil, nil)
            mpv_terminate_destroy(handle)
            self.handle = nil
        }
    }

    private func drainEvents() {
        while let handle, let event = mpv_wait_event(handle, 0)?.pointee, event.event_id != MPV_EVENT_NONE {
            switch event.event_id {
            case MPV_EVENT_PROPERTY_CHANGE:
                guard let prop = event.data?.assumingMemoryBound(to: mpv_event_property.self).pointee else { continue }
                let name = String(cString: prop.name)
                let value: PropertyValue
                switch prop.format {
                case MPV_FORMAT_FLAG: value = .flag(prop.data.assumingMemoryBound(to: Int32.self).pointee != 0)
                case MPV_FORMAT_DOUBLE: value = .double(prop.data.assumingMemoryBound(to: Double.self).pointee)
                case MPV_FORMAT_STRING:
                    value = .string(String(cString: prop.data.assumingMemoryBound(to: UnsafePointer<CChar>.self).pointee))
                default: value = .none
                }
                onProperty?(name, value)
            case MPV_EVENT_LOG_MESSAGE:
                if let msg = event.data?.assumingMemoryBound(to: mpv_event_log_message.self).pointee {
                    log.debug("[\(String(cString: msg.prefix), privacy: .public)] \(String(cString: msg.text).trimmingCharacters(in: .newlines), privacy: .public)")
                }
            case MPV_EVENT_END_FILE:
                if let end = event.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee {
                    let failed = end.reason == MPV_END_FILE_REASON_ERROR
                    onEndFile?(failed, failed ? String(cString: mpv_error_string(end.error)) : nil)
                }
                onEvent?(event.event_id)
            case MPV_EVENT_SHUTDOWN:
                return
            default:
                if event.error < 0 {
                    log.error("mpv event \(String(cString: mpv_event_name(event.event_id)), privacy: .public): \(String(cString: mpv_error_string(event.error)), privacy: .public)")
                }
                onEvent?(event.event_id)
            }
        }
    }

    private func check(_ status: Int32, _ what: @autoclosure () -> String) {
        guard status < 0 else { return }
        let action = what(), reason = String(cString: mpv_error_string(status))
        log.error("mpv \(action, privacy: .public) failed: \(reason, privacy: .public)")
    }
}

/// Observable playback state + controls for one video surface.
@Observable
final class MPVPlayer {
    let layer = MPVMetalLayer()

    private(set) var isPaused = true
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var bufferedUntil: Double = 0
    private(set) var isBuffering = false
    private(set) var isLoading = false
    private(set) var hasEnded = false
    private(set) var volume: Double = 100
    private(set) var isMuted = false
    private(set) var speed: Double = 1
    /// Plays the video again from the start when it ends (so the queue doesn't advance).
    private(set) var isLooping = false
    private(set) var videoSize: CGSize?
    private(set) var failure: String?
    /// mpv's active hardware decoder ("videotoolbox"), or "no"/empty for software decoding.
    private(set) var hardwareDecoder: String?

    /// Fired (on the main actor) as playback time advances; used by SponsorBlock.
    @ObservationIgnored var onTimeChange: ((Double) -> Void)?
    /// Fired when playback pauses or resumes.
    @ObservationIgnored var onPauseChange: ((Bool) -> Void)?
    /// Fired when a load fails before any frame played (e.g. HTTP 403), so the owner can retry.
    @ObservationIgnored var onLoadFailure: ((String) -> Void)?
    /// Fired when the video opened but its separate audio did not: mpv then plays it silently.
    @ObservationIgnored var onAudioMissing: (() -> Void)?
    /// Fired with the position when YouTube refused a request inside the video. mpv then acts as if
    /// the file ended there: playback jumps to the end, or the sound goes on over a still picture.
    @ObservationIgnored var onSeekRefused: ((Double) -> Void)?
    /// mpv has nothing more to download: the buffer is full, or it believes the file ended.
    @ObservationIgnored private var downloadIdle = false
    /// Seconds in a row that `downloadIdle` came with an empty buffer; -1 once reported.
    @ObservationIgnored private var emptySeconds = 0
    @ObservationIgnored private var lastEmptyCheck = Date.distantPast
    /// Where playback last jumped to (a seek, or the start of a load), and when.
    @ObservationIgnored private var lastJump: (target: Double, at: Date)?
    @ObservationIgnored private var expectsAudio = false
    /// On while time advances; off when playback pauses, ends or stops.
    @ObservationIgnored private let keepAwake = KeepAwake()
    /// Counts `load` calls, so a late check doesn't judge a newer file.
    @ObservationIgnored private var loadCount = 0
    /// Fired once when playback reaches the end (keep-open holds the last frame).
    @ObservationIgnored var onEnded: (() -> Void)?
    /// Playback stalled waiting for data; the argument is mpv's download rate in Mbit/s.
    @ObservationIgnored var onStall: ((Double) -> Void)?
    @ObservationIgnored private var playedSinceLoad = false

    @ObservationIgnored private let core: MPVCore?
    @ObservationIgnored private var lastPublishedPosition: Double = -1

    struct Options {
        var hardwareDecoding = true
        var bufferMB = 150
        var speed = 1.0
        /// Shorts loop forever, like YouTube's.
        var loop = false
        /// Seconds; positive plays the audio later (Bluetooth latency).
        var audioDelay = 0.0
        /// Show HDR video in HDR on screens that have the headroom (EDR), as Safari does.
        var hdr = true
    }

    init(options: Options) {
        isLooping = options.loop
        layer.backgroundColor = NSColor.black.cgColor
        layer.framebufferOnly = true
        // While the host view changes size (page ↔ fullscreen ↔ PiP, window resize), Core
        // Animation scales the frames to it, so animations stay smooth. Once the size settles,
        // mpv renders at exactly that many pixels (`surfaceResized`): Core Animation's scaling
        // is plain bilinear, which made text and edges jagged on a 1× screen.
        // Stretch a frame over the layer when their sizes differ (for a moment, while the render
        // size changes). With an aspect gravity a Metal layer does not scale its frames at all.
        layer.contentsGravity = .resize
        // Lets the layer go brighter than SDR white (EDR) when mpv hands it HDR frames; SDR
        // video is unaffected.
        layer.wantsExtendedDynamicRangeContent = options.hdr
        layer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        layer.drawableSize = Self.renderSize(for: CGSize(width: 1920, height: 1080))

        core = MPVCore(layer: layer, options: [
            // Cheap scalers and no extra passes, except for downscaling: a 4K or 1080p video in
            // a window or in PiP is shrunk 2–6×, and bilinear aliases badly at those ratios.
            ("profile", "fast"),
            ("dscale", "hermite"),
            ("correct-downscaling", "yes"),
            ("vo", "gpu-next"),
            ("gpu-api", "vulkan"),
            ("gpu-context", "moltenvk"),
            // Core Audio needs interleaved stereo on macOS 27: it rejects the planar float that
            // YouTube's Opus decodes to (mpv-player/mpv#18384), and mpv then falls back to
            // AVFoundation, which queues 3–4 s of audio, so mute, volume and speed changes
            // were heard that late. YouTube audio is stereo, so nothing is downmixed.
            ("audio-format", "float"),
            ("audio-channels", "stereo"),
            ("hwdec", options.hardwareDecoding ? "videotoolbox" : "no"),
            // HDR video: output in its own colour space (an HDR swapchain on the Metal layer)
            // instead of tone-mapping it down to SDR. mpv only switches for HDR content.
            ("target-colorspace-hint", options.hdr ? "yes" : "no"),
            ("ytdl", "no"),
            ("idle", "yes"),
            ("keep-open", "yes"),
            ("osc", "no"),
            // mpv's built-in Lua UI scripts (each a thread + Lua VM); Velvet draws its own UI.
            ("load-scripts", "no"),
            ("load-stats-overlay", "no"),
            ("load-console", "no"),
            ("load-select", "no"),
            ("load-positioning", "no"),
            ("load-commands", "no"),
            ("load-context-menu", "no"),
            ("load-auto-profiles", "no"),
            // Fewer spare decoded frames held by the hardware decoder (default 6).
            ("hwdec-extra-frames", "2"),
            ("input-default-bindings", "no"),
            ("input-vo-keyboard", "no"),
            ("input-media-keys", "no"),
            ("cache", "yes"),
            // Buffer by time (30s ahead is plenty to ride out hiccups); the MB setting is only a
            // ceiling. mpv's default prefetches up to an hour, i.e. always filling the cap.
            ("cache-secs", "30"),
            ("demuxer-max-bytes", "\(options.bufferMB)MiB"),
            ("demuxer-max-back-bytes", "20MiB"),
            ("network-timeout", "15"),
            // YouTube throttles open-ended range requests to ~500 KB/s; 10 MB chunks get full speed.
            // YouTube sometimes refuses a good link for a moment (HTTP 403), at the start or at a
            // seek. Without a retry, a refused audio link meant a silent video, and a refused seek
            // a stalled one. Tries again at once and after 1 s; links refused for longer stay
            // refused, and PlayerSession then gets fresh ones.
            ("stream-lavf-o", "request_size=10485760,reconnect_on_http_error=403,reconnect_delay_max=1"),
            ("speed", String(options.speed)),
            ("loop-file", options.loop ? "inf" : "no"),
            ("audio-delay", String(options.audioDelay)),
            ("volume", "100"),
            ("volume-max", "150"),
            // Captions: YouTube-like translucent box, clear of the controls.
            ("sub-font", "SF Pro Display"),
            ("sub-font-size", "40"),
            ("sub-border-style", "background-box"),
            ("sub-back-color", "#B3000000"),
            ("sub-color", "#FFFFFFFF"),
            ("sub-margin-y", "48"),
            ("sub-auto", "no"),
        ])
        layer.onRenderSizeApplied = { [weak self] in
            Task { @MainActor in self?.layerHost?.syncDrawable() }
        }
        guard let core else {
            failure = "Couldn't start the video engine."
            return
        }
        speed = options.speed

        for (name, format) in [
            ("pause", MPV_FORMAT_FLAG), ("paused-for-cache", MPV_FORMAT_FLAG), ("eof-reached", MPV_FORMAT_FLAG),
            ("demuxer-cache-idle", MPV_FORMAT_FLAG),
            ("mute", MPV_FORMAT_FLAG), ("time-pos", MPV_FORMAT_DOUBLE), ("duration", MPV_FORMAT_DOUBLE),
            ("demuxer-cache-time", MPV_FORMAT_DOUBLE), ("volume", MPV_FORMAT_DOUBLE), ("speed", MPV_FORMAT_DOUBLE),
            ("video-params/w", MPV_FORMAT_DOUBLE), ("video-params/h", MPV_FORMAT_DOUBLE),
            ("video-params/gamma", MPV_FORMAT_STRING), ("video-target-params/gamma", MPV_FORMAT_STRING),
            ("hwdec-current", MPV_FORMAT_STRING), ("video-codec", MPV_FORMAT_STRING),
        ] as [(String, mpv_format)] {
            core.observe(name, format)
        }

        core.onProperty = { [weak self] name, value in
            Task { @MainActor in self?.apply(name, value) }
        }
        core.onEvent = { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        core.onEndFile = { [weak self] failed, message in
            guard failed else { return }
            Task { @MainActor in
                guard let self, !self.playedSinceLoad else { return }
                self.onLoadFailure?(message ?? "Couldn't open the stream.")
            }
        }
    }

    deinit {
        core?.shutdown()
    }

    // MARK: - Loading

    /// Plays a resolved selection; separate audio is attached as an external track.
    func load(_ selection: StreamInfo.Selection, startAt: Double = 0, autoplay: Bool = true) {
        guard let core else { return }
        failure = nil
        hasEnded = false
        isLoading = true
        playedSinceLoad = false
        core.set("video-aspect-override", "no")
        position = startAt
        lastPublishedPosition = -1

        if let ua = selection.video.httpHeaders["User-Agent"] { core.set("user-agent", ua) }
        let extra = selection.video.httpHeaders
            .filter { $0.key != "User-Agent" }
            .map { "\($0.key): \($0.value)" }
        core.set("http-header-fields", extra.map(Self.escapeListItem).joined(separator: ","))

        var fileOptions: [String] = []
        loadCount += 1
        lastJump = (startAt, Date())
        emptySeconds = 0
        expectsAudio = selection.audio != nil
        if let audio = selection.audio {
            var link = audio.url.absoluteString
            #if DEBUG
            // `-VelvetBreakAudio <n>`: the first n loads get an audio link that YouTube refuses.
            if loadCount <= UserDefaults.standard.integer(forKey: "VelvetBreakAudio") {
                link = link.replacingOccurrences(of: "&expire=", with: "&expire=1")
                    .replacingOccurrences(of: "?expire=", with: "?expire=1")
            }
            #endif
            fileOptions.append("audio-file=\(Self.quoted(link))")
        }
        if startAt > 1 { fileOptions.append("start=\(Int(startAt))") }
        core.setFlag("pause", !autoplay)
        // loadfile <url> <flags> <index> <options>
        core.command(["loadfile", selection.video.url.absoluteString, "replace", "-1", fileOptions.joined(separator: ",")])
    }

    /// mpv's `%length%value` quoting, safe for URLs containing commas or '='.
    private static func quoted(_ value: String) -> String { "%\(value.utf8.count)%\(value)" }

    private static func escapeListItem(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ",", with: "\\,")
    }

    // MARK: - Hosting (inline vs Picture in Picture)

    /// True while the video is shown in the Picture in Picture window.
    private(set) var isInPictureInPicture = false
    @ObservationIgnored private weak var inlineSurface: MPVSurfaceView?
    @ObservationIgnored private weak var layerHost: MPVSurfaceView?
    /// Keeps the PiP window's play/pause button in sync.
    @ObservationIgnored var onPictureInPicturePauseChange: ((Bool) -> Void)?

    /// The page's player view. It takes the layer unless PiP currently has it.
    func registerInlineSurface(_ view: MPVSurfaceView) {
        inlineSurface = view
        if !isInPictureInPicture { host(in: view) }
    }

    var inlineView: MPVSurfaceView? { inlineSurface }

    func host(in view: MPVSurfaceView) {
        guard layerHost !== view else { return }
        layerHost?.release()
        view.onPixelSize = { [weak self] in self?.surfaceResized($0) }
        view.adopt(layer)
        layerHost = view
    }

    /// Moves the layer into a fresh view for the PiP window. The page's player keeps a still of
    /// the current frame, so the window doesn't show a black hole while it slides away (Spaces).
    func makePictureInPictureView() -> MPVSurfaceView {
        let view = MPVSurfaceView()
        isInPictureInPicture = true
        host(in: view)
        return view
    }

    /// Leaves a still of the current frame on the page while the video is in PiP. Grabbing
    /// it takes mpv a few hundred ms, so it runs after the PiP window is already up.
    func leaveStillOnPage() {
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, self.isInPictureInPicture else { return }
            self.inlineSurface?.showStill(self.core?.snapshot())
        }
    }

    /// PiP ended: give the layer back to the page's player view.
    func returnFromPictureInPicture() {
        isInPictureInPicture = false
        if let inlineSurface { host(in: inlineSurface) }
    }

    // MARK: - Render size

    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var aspectNudge = false

    /// The host view's size in pixels, as last reported.
    @ObservationIgnored private var surfacePixels: CGSize?

    /// The size mpv renders at: the video fitted into the host view, in pixels, so what mpv
    /// draws goes to the screen 1:1. Never more than the video itself or the largest screen
    /// (a bigger view is filled by Core Animation). Without a view yet, the video's own size.
    nonisolated static func renderSize(for video: CGSize, in surface: CGSize? = nil) -> CGSize {
        let screens = NSScreen.screens.map { CGSize(width: $0.frame.width * $0.backingScaleFactor,
                                                     height: $0.frame.height * $0.backingScaleFactor) }
        let screen = screens.max { $0.width * $0.height < $1.width * $1.height } ?? CGSize(width: 2880, height: 1800)
        return renderSize(for: video, in: surface, screen: screen)
    }

    nonisolated static func renderSize(for video: CGSize, in surface: CGSize?, screen: CGSize) -> CGSize {
        guard video.width > 0, video.height > 0 else { return video }
        var scale = min(1, screen.width / video.width, screen.height / video.height)
        if let surface, surface.width > 1, surface.height > 1 {
            scale = min(scale, surface.width / video.width, surface.height / video.height)
        }
        return CGSize(width: max(2, (video.width * scale).rounded()), height: max(2, (video.height * scale).rounded()))
    }

    /// The host view changed size (or the layer moved to another view). Called for every
    /// frame of a resize or animation, so the new render size is applied once it stops.
    func surfaceResized(_ pixels: CGSize) {
        guard pixels != surfacePixels else { return }
        surfacePixels = pixels
        // Not before an announced animation ends (see `surfaceWillResize`).
        let hold = max(0, announcedUntil - CACurrentMediaTime())
        scheduleRenderSize(after: .milliseconds(60 + Int(hold * 1000)))
    }

    /// When a new video's dimensions arrive, match the drawable to them.
    private func videoDimensionsChanged() {
        // w and h arrive as separate events; settle before acting.
        scheduleRenderSize(after: .milliseconds(40))
    }

    // An animated change of size whose end is known (player full screen on and off). Without
    // this, the new render size is asked for only after the view stops, and mpv needs a
    // further 150–200 ms to draw at it: the picture stayed soft for that long after each
    // animation. Asking ahead puts the sharp frames on screen as the animation ends.

    @ObservationIgnored private var announcedTask: Task<Void, Never>?
    @ObservationIgnored private var announcedUntil: CFTimeInterval = 0
    /// The view's size before the player went to full screen, to come back to.
    @ObservationIgnored private var sizeBeforeFullscreen: CGSize?
    /// How long mpv takes to draw at a new size while it plays (measured: about 165 ms).
    private static let renderSizeLatency = 0.17

    /// The host view starts an animation of `duration` seconds that ends at `pixels`.
    /// The size the view then really has still decides (`surfaceResized`), so a wrong
    /// guess costs one more change of size, not a wrong picture.
    func surfaceWillResize(to pixels: CGSize, duration: Double) {
        guard let size = videoSize, size.width > 0, size.height > 0, pixels.width > 1, pixels.height > 1 else { return }
        let target = Self.renderSize(for: size, in: pixels)
        announcedUntil = CACurrentMediaTime() + duration
        // Larger: at once, so the frames are sharp for the whole animation (they are scaled
        // down until it ends). Smaller: late, so they are not scaled up during it.
        let grows = target.width > layer.drawableSize.width
        let delay = grows ? 0 : max(0, duration - Self.renderSizeLatency)
        announcedTask?.cancel()
        announcedTask = Task {
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard !Task.isCancelled else { return }
            requestRenderSize(target, for: size)
        }
    }

    /// The player goes to full screen in a view of `pixels`.
    func willEnterFullscreen(pixels: CGSize, duration: Double) {
        sizeBeforeFullscreen = surfacePixels
        surfaceWillResize(to: pixels, duration: duration)
    }

    /// The player goes back to the size it had before full screen.
    func willLeaveFullscreen(duration: Double) {
        guard let before = sizeBeforeFullscreen else { return }
        sizeBeforeFullscreen = nil
        surfaceWillResize(to: before, duration: duration)
    }

    private func scheduleRenderSize(after delay: Duration) {
        renderTask?.cancel()
        renderTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let size = videoSize, size.width > 0, size.height > 0 else { return }
            let target = Self.renderSize(for: size, in: surfacePixels)
            requestRenderSize(target, for: size)
            // mpv reconfigures at its next frame (about 170 ms while it plays, up to a second
            // while paused). If it never does (no video is loaded), set the size here, so the
            // layer is not left waiting.
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled, layer.applyPendingRenderSize() {
                Logger(subsystem: "com.subhash.Velvet", category: "Player").info("Render size applied without a reconfigure")
            }
            #if DEBUG
            Logger(subsystem: "com.subhash.Velvet", category: "Player")
                .debug("Render size \(Int(self.layer.drawableSize.width))×\(Int(self.layer.drawableSize.height)) (mpv took \(Int(self.layer.lastWait * 1000)) ms) for a \(Int(size.width))×\(Int(size.height)) video in \(Int(self.surfacePixels?.width ?? 0))×\(Int(self.surfacePixels?.height ?? 0)) pixels")
            #endif
        }
    }

    /// Asks mpv to draw at `target`. The layer takes the size when mpv reconfigures (see
    /// MPVMetalLayer). MPVKit's MoltenVK context only reads the size then, so nudge
    /// `video-aspect-override` by ~0.001% to make mpv reconfigure.
    private func requestRenderSize(_ target: CGSize, for video: CGSize) {
        guard target != (layer.pendingRenderSize ?? layer.drawableSize) else { return }
        layer.requestRenderSize(target)
        aspectNudge.toggle()
        let aspect = video.width / video.height * (aspectNudge ? 1.00001 : 0.99999)
        core?.set("video-aspect-override", String(format: "%.8f", aspect))
    }

    // MARK: - Controls

    #if DEBUG
    /// What mpv does with the audio now: track, output, clock and buffer.
    func debugAudioState() -> String {
        ["time-pos", "audio-pts", "avsync", "aid", "current-ao", "pause", "mute", "volume", "ao-volume", "ao-mute", "paused-for-cache",
         "demuxer-cache-duration", "video-params/h", "sid"]
            .map { "\($0)=\(core?.string($0) ?? "nil")" }
            .joined(separator: " ")
    }
    #endif

    func play() { if hasEnded { seek(to: 0) }; core?.setFlag("pause", false) }
    func pause() { core?.setFlag("pause", true) }
    func togglePause() { isPaused ? play() : pause() }

    func seek(to seconds: Double) {
        let target = max(0, duration > 0 ? min(seconds, duration - 0.5) : seconds)
        position = target
        lastJump = (target, Date())
        hasEnded = false
        core?.command(["seek", String(target), "absolute+exact"])
    }

    func seek(by delta: Double) { seek(to: position + delta) }

    func setVolume(_ value: Double) {
        core?.setDouble("volume", max(0, min(150, value)))
        if isMuted && value > 0 { core?.setFlag("mute", false) }
    }

    func toggleMute() { core?.setFlag("mute", !isMuted) }

    func setSpeed(_ value: Double) { core?.setDouble("speed", max(0.25, min(4, value))) }

    func setLooping(_ on: Bool) {
        isLooping = on
        core?.set("loop-file", on ? "inf" : "no")
    }

    func setAudioDelay(milliseconds: Int) { core?.setDouble("audio-delay", Double(milliseconds) / 1000) }

    func stop() { core?.command(["stop"]) }

    /// Shows a local caption file (replacing any current one).
    func showCaptions(file: URL, title: String, language: String) {
        core?.command(["sub-remove"])
        core?.command(["sub-add", file.path, "select", title, language])
    }

    func hideCaptions() {
        core?.command(["sub-remove"])
        core?.set("sid", "no")
    }

    // MARK: - State updates

    private func apply(_ name: String, _ value: MPVCore.PropertyValue) {
        switch (name, value) {
        case ("pause", .flag(let v)):
            if v { keepAwake.isOn = false }
            if v != isPaused { isPaused = v; onPauseChange?(v); onPictureInPicturePauseChange?(v) }
        case ("paused-for-cache", .flag(let v)):
            isBuffering = v
            if v {
                // Ahead = how much was downloaded past the playhead; speed = mpv's current
                // download rate. Little ahead and a rate under the stream's bitrate = network.
                let ahead = bufferedUntil - position
                let speed = (core?.double("cache-speed") ?? 0) * 8 / 1_000_000
                Logger(subsystem: "com.subhash.Velvet", category: "Player").info("Buffering at \(Int(self.position))s: \(ahead, format: .fixed(precision: 1))s ahead, downloading at \(speed, format: .fixed(precision: 1)) Mbit/s")
                onStall?(speed)
            }
        case ("eof-reached", .flag(let v)):
            if v, !hasEnded, let jump = lastJump, expectsAudio,
               Self.endedTooSoon(target: jump.target, duration: duration, elapsed: Date().timeIntervalSince(jump.at)) {
                keepAwake.isOn = false
                onSeekRefused?(jump.target)
                return
            }
            if v && !hasEnded { onEnded?() }
            hasEnded = v
            if v { keepAwake.isOn = false }
        case ("demuxer-cache-idle", .flag(let v)): downloadIdle = v
        case ("mute", .flag(let v)): isMuted = v
        case ("volume", .double(let v)): volume = v
        case ("speed", .double(let v)): speed = v
        case ("duration", .double(let v)): duration = v
        case ("demuxer-cache-time", .double(let v)): bufferedUntil = v
        case ("time-pos", .double(let v)):
            playedSinceLoad = true
            if !isPaused && !hasEnded { keepAwake.isOn = true } // a seek while paused also changes the time
            onTimeChange?(v)
            // mpv reports every frame; publishing ~4×/s keeps SwiftUI work negligible.
            if abs(v - lastPublishedPosition) >= 0.25 || v < lastPublishedPosition {
                lastPublishedPosition = v
                position = v
            }
            if isLoading { isLoading = false }
            checkVideoArrives(at: v)
        case ("video-params/w", .double(let w)):
            videoSize = CGSize(width: w, height: videoSize?.height ?? 0)
            videoDimensionsChanged()
        case ("video-params/h", .double(let h)):
            videoSize = CGSize(width: videoSize?.width ?? 0, height: h)
            videoDimensionsChanged()
        case ("hwdec-current", .string(let v)):
            hardwareDecoder = v
            Logger(subsystem: "com.subhash.Velvet", category: "Player").info("Decoder: \(v.isEmpty || v == "no" ? "software" : v, privacy: .public)")
        case ("video-params/gamma", .string(let v)):
            Logger(subsystem: "com.subhash.Velvet", category: "Player").info("Video transfer: \(v, privacy: .public)")
        case ("video-target-params/gamma", .string(let v)):
            // pq / hlg here means the screen gets HDR; srgb / bt.1886 means tone-mapped to SDR.
            Logger(subsystem: "com.subhash.Velvet", category: "Player").info("Output transfer: \(v, privacy: .public)")
        case ("video-codec", .string(let v)):
            Logger(subsystem: "com.subhash.Velvet", category: "Player").info("Video codec: \(v, privacy: .public)")
        default: break
        }
    }

    private func handle(_ event: mpv_event_id) {
        switch event {
        case MPV_EVENT_FILE_LOADED:
            isLoading = false
            if expectsAudio { checkAudioOpened() }
        case MPV_EVENT_END_FILE:
            isLoading = false
            keepAwake.isOn = false
        default:
            break
        }
    }

    /// Looks once a second for a video that stopped arriving far from its end.
    private func checkVideoArrives(at time: Double) {
        guard downloadIdle, expectsAudio, !isPaused, emptySeconds >= 0, duration - time > 15 else {
            if emptySeconds > 0 { emptySeconds = 0 }
            return
        }
        guard Date().timeIntervalSince(lastEmptyCheck) >= 1 else { return }
        lastEmptyCheck = Date()
        emptySeconds = (core?.double("demuxer-cache-duration") ?? 0) < 0.1 ? emptySeconds + 1 : 0
        guard emptySeconds >= 2 else { return }
        emptySeconds = -1
        onSeekRefused?(time)
    }

    /// True when the end came sooner after a jump than playback at the top speed could reach it.
    nonisolated static func endedTooSoon(target: Double, duration: Double, elapsed: Double) -> Bool {
        duration > 0 && duration - target > 15 && elapsed * 4 < duration - target - 10
    }

    /// mpv only warns when the separate audio link can't be opened, so look for the track.
    private func checkAudioOpened() {
        let load = loadCount
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, load == self.loadCount, let core = self.core,
                  core.double("track-list/count") ?? 0 > 0, // 0: stopped in the meantime
                  core.double("current-tracks/audio/id") == nil else { return }
            self.onAudioMissing?()
        }
    }

    /// Records a load failure reported elsewhere (e.g. stream resolution).
    func fail(_ message: String) {
        isLoading = false
        failure = message
    }
}
