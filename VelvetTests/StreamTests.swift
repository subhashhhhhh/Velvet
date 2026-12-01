import CoreGraphics
import Foundation
import Testing
@testable import Velvet

// MARK: - Quality tiers

@Suite struct StreamTierTests {
    @Test func youTubesLabelWinsOverThePixelSize() {
        #expect(format("a", tier: 2160, width: 3840, height: 1608).tier == 2160)
        #expect(format("a", tier: 720, width: 720, height: 1280).tier == 720)
    }

    /// The cases the code's own comment names, without a label to lean on.
    @Test(arguments: [
        (1920, 1080, 1080), (3840, 2160, 2160), (2560, 1440, 1440), (1280, 720, 720), (854, 480, 480), (640, 360, 360),
        (3840, 1608, 2160),   // 2.39:1 "2160p"
        (2560, 1080, 1440),   // 21:9 "1440p"
        (720, 1280, 720),     // vertical "720p"
        (1080, 1920, 1080),   // vertical "1080p"
        (1440, 1080, 1080),   // 4:3
        (1918, 1078, 1080),   // off by a few pixels
    ])
    func tierFromShape(_ width: Int, _ height: Int, _ expected: Int) {
        #expect(format("a", width: width, height: height).tier == expected)
    }

    /// YouTube's 144p and 240p tiers exist too; a 256×144 stream is not "360p".
    @Test(arguments: [(256, 144, 144), (426, 240, 240), (144, 256, 144)])
    func theSmallTiersAreNotRoundedUp(_ width: Int, _ height: Int, _ expected: Int) {
        #expect(format("a", width: width, height: height).tier == expected)
    }

    @Test func heightAloneIsTheTierAndNothingIsNoTier() {
        #expect(format("a", height: 1080).tier == 1080)
        #expect(format("a").tier == nil)
        #expect(format("a").resolutionLabel == "")
    }

    @Test func resolutionLabelShowsThePixelsOnlyForUnusualShapes() {
        #expect(format("a", tier: 1080, width: 1920, height: 1080).resolutionLabel == "1080p")
        #expect(format("a", tier: 1440, width: 2560, height: 1080).resolutionLabel == "1440p (2560×1080)")
        #expect(format("a", tier: 720, width: 720, height: 1280).resolutionLabel == "720p (720×1280)")
        #expect(format("a", tier: 480).resolutionLabel == "480p")
    }

    @Test func trackKindsAndProtocol() {
        let videoOnly = format("v", vcodec: "vp9", acodec: "none")
        #expect(videoOnly.hasVideo && !videoOnly.hasAudio && !videoOnly.isHLS)
        let audioOnly = format("a", vcodec: "none", acodec: "opus")
        #expect(!audioOnly.hasVideo && audioOnly.hasAudio)
        let unknown = format("u", vcodec: nil, acodec: nil)
        #expect(!unknown.hasVideo && !unknown.hasAudio)
        #expect(format("h", proto: "m3u8_native").isHLS)
        #expect(format("h", proto: "m3u8").isHLS)
        #expect(!format("h", proto: "https").isHLS)
    }

    @Test(arguments: [
        ("av01.0.08M.08", VideoCodec.av1), ("AV01.0.12M.10", .av1), ("vp9", .vp9), ("vp09.00.40.08", .vp9),
        ("avc1.640028", .h264), ("h264", .h264),
    ])
    func codecFamily(_ vcodec: String, _ expected: VideoCodec) {
        #expect(format("a", vcodec: vcodec).codecFamily == expected)
    }

    @Test func unknownCodecsHaveNoFamily() {
        #expect(format("a", vcodec: "hev1.1.6.L93").codecFamily == nil)
        #expect(format("a", vcodec: "none").codecFamily == nil)
        #expect(format("a", vcodec: nil).codecFamily == nil)
    }
}

// MARK: - Selection

@Suite struct StreamSelectionTests {
    private let ladder = [
        format("2160-vp9", tier: 2160, fps: 30, vcodec: "vp9", bitrate: 12000),
        format("1440-vp9", tier: 1440, fps: 30, vcodec: "vp9", bitrate: 6000),
        format("1080-avc", tier: 1080, fps: 30, vcodec: "avc1.640028", bitrate: 4000),
        format("1080-vp9", tier: 1080, fps: 30, vcodec: "vp9", bitrate: 2500),
        format("1080-av1", tier: 1080, fps: 30, vcodec: "av01.0.08M.08", bitrate: 2000),
        format("720-avc", tier: 720, fps: 30, vcodec: "avc1.64001F", bitrate: 2000),
        format("360-avc", tier: 360, fps: 30, vcodec: "avc1.4D401E", bitrate: 500),
        audio("opus-hi", bitrate: 130),
        format("18-muxed", tier: 360, vcodec: "avc1.42001E", acodec: "mp4a.40.2", bitrate: 600),
    ]

    @Test(arguments: [(VideoQuality.p2160, "2160-vp9"), (.p1440, "1440-vp9"), (.p720, "720-avc"), (.p480, "360-avc"), (.p360, "360-avc")])
    func picksTheBestTierWithinTheCap(_ quality: VideoQuality, _ expected: String) {
        #expect(streams(ladder).select(quality: quality, codec: .h264)?.video.id == expected)
    }

    @Test(arguments: [(VideoCodec.av1, "1080-av1"), (.vp9, "1080-vp9"), (.h264, "1080-avc")])
    func withinATierThePreferredCodecWins(_ codec: VideoCodec, _ expected: String) {
        #expect(streams(ladder).select(quality: .p1080, codec: codec)?.video.id == expected)
    }

    /// Resolution comes before codec: asking for H.264 does not drop a 1440p cap to 1080p.
    @Test func resolutionOutranksTheCodecPreference() {
        #expect(streams(ladder).select(quality: .p1440, codec: .h264)?.video.id == "1440-vp9")
    }

    @Test func theSecondChoiceCodecIsUsedWhenTheFirstIsMissing() {
        let formats = ladder.filter { $0.id != "1080-av1" }
        #expect(streams(formats).select(quality: .p1080, codec: .av1)?.video.id == "1080-vp9")
        let h264Only = ladder.filter { $0.id != "1080-av1" && $0.id != "1080-vp9" }
        #expect(streams(h264Only).select(quality: .p1080, codec: .av1)?.video.id == "1080-avc")
    }

    @Test func autoQualityUsesTheDisplayLimit() {
        #expect(streams(ladder).select(quality: .auto, codec: .vp9, displayLimit: 1440)?.video.id == "1440-vp9")
        #expect(streams(ladder).select(quality: .auto, codec: .vp9, displayLimit: 1620)?.video.id == "1440-vp9")
        #expect(streams(ladder).select(quality: .auto, codec: .vp9, displayLimit: nil)?.video.id == "2160-vp9")
    }

    @Test func anExplicitQualityIgnoresTheDisplayLimit() {
        #expect(streams(ladder).select(quality: .p2160, codec: .vp9, displayLimit: 1080)?.video.id == "2160-vp9")
    }

    @Test func sameTierAndCodecPrefersFrameRateThenBitrate() {
        let formats = [
            format("30-hi", tier: 1080, fps: 30, vcodec: "vp9", bitrate: 9000),
            format("60-lo", tier: 1080, fps: 60, vcodec: "vp9", bitrate: 3000),
            format("60-hi", tier: 1080, fps: 60, vcodec: "vp9", bitrate: 4000),
            audio("a"),
        ]
        #expect(streams(formats).select(quality: .p1080, codec: .vp9)?.video.id == "60-hi")
    }

    /// A cap is a cap. When no stream fits it, the closest one above it is the least bad;
    /// the HLS path already does this. Picking the largest stream decodes 4K for a 360p request.
    @Test func whenNothingFitsTheCapTheSmallestStreamIsUsed() {
        let formats = ladder.filter { ($0.tier ?? 0) >= 1080 && !$0.hasAudio } + [audio("a")]
        #expect(streams(formats).select(quality: .p360, codec: .vp9)?.video.tier == 1080)
        #expect(streams(formats).select(quality: .p720, codec: .h264)?.video.id == "1080-avc")
    }

    @Test func separateStreamsGetTheBestAudio() {
        let selection = streams(ladder).select(quality: .p1080, codec: .vp9)
        #expect(selection?.audio?.id == "opus-hi")
    }

    @Test func videoOnlyStreamsAreChosenOverMuxedOnes() {
        #expect(streams(ladder).select(quality: .p360, codec: .h264)?.video.id == "360-avc")
    }

    @Test func muxedIsTheFallbackAndNeedsNoSeparateAudio() {
        let formats = [
            format("18", tier: 360, vcodec: "avc1.42001E", acodec: "mp4a.40.2", bitrate: 600),
            format("22", tier: 720, vcodec: "avc1.64001F", acodec: "mp4a.40.2", bitrate: 1500),
            audio("a"),
        ]
        let selection = streams(formats).select(quality: .p1080, codec: .vp9)
        #expect(selection?.video.id == "22")
        #expect(selection?.audio == nil)
    }

    @Test func nothingPlayableSelectsNothing() {
        #expect(streams([]).select(quality: .p1080, codec: .auto) == nil)
        #expect(streams([audio("a")]).select(quality: .p1080, codec: .auto) == nil)
        #expect(streams([format("storyboard", vcodec: "none", acodec: "none")]).select(quality: .p1080, codec: .auto) == nil)
    }

    // MARK: Live / HLS

    private let hls = [
        format("hls-360", tier: 360, fps: 30, acodec: "mp4a.40.2", bitrate: 800, proto: "m3u8_native"),
        format("hls-720", tier: 720, fps: 30, acodec: "mp4a.40.2", bitrate: 2500, proto: "m3u8_native"),
        format("hls-1080-30", tier: 1080, fps: 30, acodec: "mp4a.40.2", bitrate: 4500, proto: "m3u8_native"),
        format("hls-1080-60", tier: 1080, fps: 60, acodec: "mp4a.40.2", bitrate: 6000, proto: "m3u8_native"),
    ]

    @Test func liveUsesHLSWithAudioIncluded() {
        // DASH streams are listed too, but a live stream must not use them.
        let formats = hls + [format("dash-1080", tier: 1080, vcodec: "vp9"), audio("a")]
        let selection = streams(formats, isLive: true).select(quality: .p1080, codec: .vp9)
        #expect(selection?.video.id == "hls-1080-60")
        #expect(selection?.audio == nil)
    }

    @Test func liveRespectsTheCap() {
        #expect(streams(hls, isLive: true).select(quality: .p720, codec: .auto)?.video.id == "hls-720")
        #expect(streams(hls, isLive: true).select(quality: .auto, codec: .auto, displayLimit: 900)?.video.id == "hls-720")
    }

    @Test func liveAboveTheCapUsesTheSmallestVariant() {
        let formats = hls.filter { ($0.tier ?? 0) >= 720 }
        #expect(streams(formats, isLive: true).select(quality: .p360, codec: .auto)?.video.id == "hls-720")
    }

    @Test func anHLSOnlyVideoIsPlayedThroughHLS() {
        #expect(streams(hls).select(quality: .p1080, codec: .auto)?.video.id == "hls-1080-60")
    }

    @Test func audioOnlyHLSVariantsAreNotVideo() {
        let formats = [format("hls-audio", vcodec: "none", acodec: "mp4a.40.2", proto: "m3u8_native")] + hls
        #expect(streams(formats, isLive: true).select(quality: .p360, codec: .auto)?.video.id == "hls-360")
    }

    // MARK: Audio

    @Test func audioPrefersTheOriginalLanguage() {
        let formats = [audio("dub", bitrate: 160, audioClass: 3), audio("orig", bitrate: 70, audioClass: 1, isDefault: true)]
        #expect(streams(formats).bestAudio()?.id == "orig")
    }

    @Test func audioAvoidsTheCompressedVariant() {
        let formats = [audio("251-drc", bitrate: 160, isDefault: true, isDRC: true), audio("251", bitrate: 130, isDefault: true)]
        #expect(streams(formats).bestAudio()?.id == "251")
    }

    @Test func aCompressedTrackIsBetterThanNone() {
        #expect(streams([audio("251-drc", isDRC: true)]).bestAudio()?.id == "251-drc")
    }

    @Test func audioPrefersOpusThenClassThenBitrate() {
        let formats = [
            audio("aac-hi", codec: "mp4a.40.2", bitrate: 256, audioClass: 3),
            audio("opus-lo", bitrate: 50, audioClass: 1),
            audio("opus-med", bitrate: 70, audioClass: 2),
        ]
        #expect(streams(formats).bestAudio()?.id == "opus-med")
        let sameClass = [audio("a", bitrate: 100, audioClass: 2), audio("b", bitrate: 130, audioClass: 2), audio("c", bitrate: 110, audioClass: 2)]
        #expect(streams(sameClass).bestAudio()?.id == "b")
        // The class decides even when a lower class reports more bitrate.
        let classFirst = [audio("low", bitrate: 200, audioClass: 1), audio("high", bitrate: 100, audioClass: 3)]
        #expect(streams(classFirst).bestAudio()?.id == "high")
    }

    @Test func audioIgnoresVideoAndHLSStreams() {
        let formats = [
            format("muxed", tier: 360, acodec: "mp4a.40.2", bitrate: 900),
            format("hls-audio", vcodec: "none", acodec: "mp4a.40.2", bitrate: 900, proto: "m3u8"),
        ]
        #expect(streams(formats).bestAudio() == nil)
    }

    @Test func selectionWaitsForTheLaterEmbargo() {
        let early = Date(timeIntervalSince1970: 1000), late = Date(timeIntervalSince1970: 1004)
        let video = format("v", tier: 1080, availableAt: late)
        let sound = format("a", vcodec: "none", acodec: "opus", availableAt: early)
        #expect(StreamInfo.Selection(video: video, audio: sound).availableAt == late)
        #expect(StreamInfo.Selection(video: format("v", tier: 1080), audio: sound).availableAt == early)
        #expect(StreamInfo.Selection(video: format("v", tier: 1080), audio: nil).availableAt == nil)
    }

    @Test func codecPreferenceOrders() {
        #expect(StreamInfo.codecPreference(.av1) == [.av1, .vp9, .h264])
        #expect(StreamInfo.codecPreference(.vp9) == [.vp9, .av1, .h264])
        #expect(StreamInfo.codecPreference(.h264) == [.h264, .vp9, .av1])
        let auto = StreamInfo.codecPreference(.auto)
        #expect(Set(auto) == [.av1, .vp9, .h264])
        #expect(auto.count == 3)
    }

    @Test func linksExpireTenMinutesEarly() {
        func info(expiresIn seconds: TimeInterval) -> StreamInfo {
            StreamInfo(videoId: "v", title: "", channel: nil, duration: nil, isLive: false, formats: [], expires: Date().addingTimeInterval(seconds))
        }
        #expect(info(expiresIn: -1).isExpired)
        #expect(info(expiresIn: 9 * 60).isExpired)
        #expect(!info(expiresIn: 11 * 60).isExpired)
        #expect(!info(expiresIn: 6 * 60 * 60).isExpired)
    }
}

// MARK: - yt-dlp output

@Suite struct YtDlpParsingTests {
    private let dump = J(#"""
    {
      "id": "dQw4w9WgXcQ", "title": "A video", "channel": "The Channel", "uploader": "The Uploader", "duration": 212.5, "is_live": false,
      "language": "en",
      "formats": [
        {"format_id": "sb0", "url": "https://i.ytimg.com/sb/storyboard.jpg", "protocol": "mhtml", "vcodec": "none", "acodec": "none", "format_note": "storyboard"},
        {"format_id": "251", "url": "https://r1.googlevideo.com/a?expire=1900000600&id=1", "ext": "webm", "protocol": "https", "vcodec": "none", "acodec": "opus",
         "tbr": 128.5, "language": "en", "language_preference": 10, "format_note": "medium", "available_at": 1700000004,
         "http_headers": {"User-Agent": "UA/1.0", "Accept": "*/*", "X-Number": 5}},
        {"format_id": "251-drc", "url": "https://r1.googlevideo.com/a?expire=1900000500&id=2", "vcodec": "none", "acodec": "opus", "format_note": "medium, DRC", "language_preference": -1},
        {"format_id": "140-dub", "url": "https://r1.googlevideo.com/a?expire=1900000700&id=3", "vcodec": "none", "acodec": "mp4a.40.2", "format_note": "English original (default), low"},
        {"format_id": "299", "url": "https://r1.googlevideo.com/v?expire=1900000000&id=4", "ext": "mp4", "vcodec": "avc1.64002A", "acodec": "none",
         "width": 1920, "height": 1080, "fps": 60, "tbr": 5500, "format_note": "1080p60"},
        {"format_id": "313", "url": "https://r1.googlevideo.com/v?expire=1900000900&id=5", "vcodec": "vp9", "acodec": "none", "width": 3840, "height": 1608, "format_note": "2160p"},
        {"format_id": "616", "url": "https://manifest.googlevideo.com/hls.m3u8", "protocol": "m3u8_native", "vcodec": "vp09.00.40.08", "acodec": "none", "width": 1920, "height": 1080, "format_note": "Premium"},
        {"format_id": "no-url", "vcodec": "vp9"},
        {"url": "https://r1.googlevideo.com/v?id=6", "vcodec": "vp9"},
        {"format_id": "bad-url", "url": "", "vcodec": "vp9"}
      ],
      "chapters": [
        {"start_time": 0, "end_time": 60, "title": "Intro"},
        {"start_time": 60, "title": "Main"},
        {"end_time": 200, "title": "No start"},
        {"start_time": 120}
      ]
    }
    """#)

    @Test func readsTheVideo() throws {
        let info = try #require(StreamInfo(ytdlp: dump))
        #expect(info.videoId == "dQw4w9WgXcQ")
        #expect(info.title == "A video")
        #expect(info.channel == "The Channel")
        #expect(info.duration == 212.5)
        #expect(info.isLive == false)
        #expect(info.formats.map(\.id) == ["sb0", "251", "251-drc", "140-dub", "299", "313", "616"])
    }

    @Test func readsAFormat() throws {
        let f = try #require(StreamInfo(ytdlp: dump)?.formats.first { $0.id == "299" })
        #expect(f.url == URL(string: "https://r1.googlevideo.com/v?expire=1900000000&id=4"))
        #expect(f.ext == "mp4")
        #expect(f.protocolName == "https")
        #expect(f.width == 1920)
        #expect(f.height == 1080)
        #expect(f.qualityLabel == 1080)
        #expect(f.fps == 60)
        #expect(f.vcodec == "avc1.64002A")
        #expect(f.bitrate == 5500)
        #expect(f.hasVideo && !f.hasAudio)
        #expect(f.availableAt == nil)
        #expect(f.httpHeaders.isEmpty)
    }

    @Test func readsAudioDetails() throws {
        let formats = try #require(StreamInfo(ytdlp: dump)).formats
        let opus = try #require(formats.first { $0.id == "251" })
        #expect(opus.audioClass == 2)
        #expect(opus.isDefaultAudio)
        #expect(!opus.isDRC)
        #expect(opus.language == "en")
        #expect(opus.bitrate == 128.5)
        #expect(opus.availableAt == Date(timeIntervalSince1970: 1700000004))
        #expect(opus.httpHeaders == ["User-Agent": "UA/1.0", "Accept": "*/*"])
        #expect(opus.qualityLabel == nil)

        let drc = try #require(formats.first { $0.id == "251-drc" })
        #expect(drc.isDRC)
        #expect(!drc.isDefaultAudio)

        // On videos with several audio tracks yt-dlp puts the track's name first:
        // "<language> original (default), <class>". The class is still there to be read.
        let dub = try #require(formats.first { $0.id == "140-dub" })
        #expect(dub.isDefaultAudio)
        #expect(dub.audioClass == 1)
    }

    @Test func aLabelIsOnlyTakenFromANoteThatStartsWithOne() throws {
        let formats = try #require(StreamInfo(ytdlp: dump)).formats
        #expect(formats.first { $0.id == "313" }?.qualityLabel == 2160)
        #expect(formats.first { $0.id == "313" }?.tier == 2160)
        let premium = try #require(formats.first { $0.id == "616" })
        #expect(premium.qualityLabel == nil)
        #expect(premium.tier == 1080)
        #expect(premium.isHLS)
        #expect(premium.codecFamily == .vp9)
    }

    @Test func expiryIsTheEarliestLink() throws {
        #expect(try #require(StreamInfo(ytdlp: dump)).expires == Date(timeIntervalSince1970: 1900000000))
    }

    @Test func withoutExpiryParametersLinksGetADefaultLifetime() throws {
        let start = Date()
        let vod = try #require(StreamInfo(ytdlp: J(#"{"id": "v", "formats": [{"format_id": "1", "url": "https://example.com/v"}]}"#)))
        #expect(abs(vod.expires.timeIntervalSince(start) - 5 * 60 * 60) < 5)
        let live = try #require(StreamInfo(ytdlp: J(#"{"id": "v", "is_live": true, "formats": []}"#)))
        #expect(live.isLive)
        #expect(abs(live.expires.timeIntervalSince(start) - 30 * 60) < 5)
    }

    @Test func chaptersNeedAStartAndATitle() throws {
        let info = try #require(StreamInfo(ytdlp: dump))
        #expect(info.chapters == [Chapter(start: 0, end: 60, title: "Intro"), Chapter(start: 60, end: nil, title: "Main")])
    }

    @Test func aDumpWithoutAnIdIsNotAVideo() {
        #expect(StreamInfo(ytdlp: J(#"{"title": "no id", "formats": []}"#)) == nil)
        #expect(StreamInfo(ytdlp: .null) == nil)
    }

    @Test func missingFieldsGetDefaults() throws {
        let info = try #require(StreamInfo(ytdlp: J(#"{"id": "v", "uploader": "Uploader"}"#)))
        #expect(info.title == "")
        #expect(info.channel == "Uploader")
        #expect(info.duration == nil)
        #expect(!info.isLive)
        #expect(info.formats.isEmpty)
        #expect(info.chapters.isEmpty)
        #expect(info.captions.isEmpty)
    }

    /// The whole path: a parsed dump selects the streams the user asked for.
    @Test func aParsedDumpSelectsStreams() throws {
        let info = try #require(StreamInfo(ytdlp: dump))
        let selection = try #require(info.select(quality: .p1080, codec: .h264))
        #expect(selection.video.id == "299")
        #expect(selection.audio?.id == "251")
    }
}

// MARK: - Restrictions

@Suite struct PlaybackRestrictionTests {
    @Test(arguments: [
        ("Join this channel to get access to members-only content like this video.", PlaybackRestriction.membersOnly),
        ("This video is available to this channel's members on level: Gold (or any higher level). Join this channel to get access.", .membersOnly),
        ("This video is Members Only", .membersOnly),
        ("Sign in to confirm your age. This video may be inappropriate for some users.", .ageRestricted),
        ("This video is age-restricted", .ageRestricted),
        ("Private video. Sign in if you've been granted access to this video", .privateVideo),
        ("Video unavailable. This video is not available", .unavailable),
        ("This video has been removed by the uploader", .unavailable),
    ])
    func recognisesYtDlpMessages(_ message: String, _ expected: PlaybackRestriction) {
        #expect(PlaybackRestriction(ytdlpError: message) == expected)
    }

    @Test(arguments: ["HTTP Error 403: Forbidden", "Unable to download webpage: timed out", "", "Sign in to confirm you're not a bot"])
    func otherErrorsAreNotRestrictions(_ message: String) {
        #expect(PlaybackRestriction(ytdlpError: message) == nil)
    }

    @Test func everyRestrictionExplainsItself() {
        for r in [PlaybackRestriction.membersOnly, .ageRestricted, .privateVideo, .unavailable] {
            #expect(r.errorDescription?.isEmpty == false)
            #expect(!r.symbol.isEmpty)
        }
    }
}

// MARK: - Render size

/// mpv must draw exactly the pixels the view shows: any second scaling by Core Animation
/// is bilinear and makes text jagged on a 1× screen.
@Suite struct RenderSizeTests {
    private let hd = CGSize(width: 1920, height: 1080)
    private let uhd = CGSize(width: 3840, height: 2160)
    private let fullHDScreen = CGSize(width: 1920, height: 1080)
    private let retina = CGSize(width: 2880, height: 1800)

    @Test func aViewWithTheVideosShapeIsFilledPixelForPixel() {
        #expect(MPVPlayer.renderSize(for: uhd, in: CGSize(width: 1012, height: 569), screen: fullHDScreen) == CGSize(width: 1012, height: 569))
        #expect(MPVPlayer.renderSize(for: hd, in: CGSize(width: 320, height: 180), screen: fullHDScreen) == CGSize(width: 320, height: 180))
        #expect(MPVPlayer.renderSize(for: uhd, in: fullHDScreen, screen: fullHDScreen) == fullHDScreen)
    }

    @Test func theVideoIsFittedInsideAViewOfAnotherShape() {
        // A theater band wider than the video: the height decides.
        #expect(MPVPlayer.renderSize(for: hd, in: CGSize(width: 1614, height: 720), screen: fullHDScreen) == CGSize(width: 1280, height: 720))
        // A vertical video in a wide view.
        #expect(MPVPlayer.renderSize(for: CGSize(width: 1080, height: 1920), in: CGSize(width: 1000, height: 600), screen: fullHDScreen)
            == CGSize(width: 338, height: 600))
    }

    @Test func neverMoreThanTheVideoItself() {
        #expect(MPVPlayer.renderSize(for: CGSize(width: 640, height: 360), in: fullHDScreen, screen: fullHDScreen) == CGSize(width: 640, height: 360))
        #expect(MPVPlayer.renderSize(for: hd, in: CGSize(width: 2560, height: 1440), screen: retina) == hd)
    }

    @Test func neverMoreThanTheScreen() {
        #expect(MPVPlayer.renderSize(for: uhd, in: CGSize(width: 5000, height: 3000), screen: fullHDScreen) == fullHDScreen)
        #expect(MPVPlayer.renderSize(for: uhd, in: nil, screen: retina) == CGSize(width: 2880, height: 1620))
    }

    @Test func withoutAViewTheVideosOwnSizeIsUsed() {
        #expect(MPVPlayer.renderSize(for: hd, in: nil, screen: retina) == hd)
        // A view that has no size yet is not a view.
        #expect(MPVPlayer.renderSize(for: hd, in: .zero, screen: retina) == hd)
    }

    @Test func aDegenerateSizeDoesNotCollapseTheDrawable() {
        let tiny = MPVPlayer.renderSize(for: hd, in: CGSize(width: 2, height: 2), screen: fullHDScreen)
        #expect(tiny.width >= 2 && tiny.height >= 2)
        #expect(MPVPlayer.renderSize(for: .zero, in: fullHDScreen, screen: fullHDScreen) == .zero)
    }
}
