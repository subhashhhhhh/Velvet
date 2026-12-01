import Foundation
import Testing
@testable import Velvet

// MARK: - Fixtures

/// A `lockupViewModel` as the home feed sends it: channel in the first metadata row,
/// views and age in the second.
private func lockup(
    id: String = "vid00000001",
    type: String? = "LOCKUP_CONTENT_TYPE_VIDEO",
    title: String = "A title",
    channel: String = "Some Channel",
    secondRow: [String] = ["1.2M views", "3 days ago"],
    badges: String = #"[{"thumbnailBadgeViewModel":{"text":"12:04","badgeStyle":"THUMBNAIL_OVERLAY_BADGE_STYLE_DEFAULT"}}]"#
) -> JSON {
    let parts = secondRow.map { #"{"text":{"content":"\#($0)"}}"# }.joined(separator: ",")
    let typeField = type.map { #""contentType":"\#($0)","# } ?? ""
    return J(#"""
    {
      "contentId": "\#(id)",
      \#(typeField)
      "contentImage": {"thumbnailViewModel": {
        "image": {"sources": [
          {"url": "https://i.ytimg.com/vi/\#(id)/hq720.jpg", "width": 720, "height": 404},
          {"url": "//i.ytimg.com/vi/\#(id)/small.jpg", "width": 168, "height": 94}
        ]},
        "overlays": [{"thumbnailOverlayBadgeViewModel": {"thumbnailBadges": \#(badges)}}]
      }},
      "metadata": {"lockupMetadataViewModel": {
        "title": {"content": "\#(title)"},
        "image": {"decoratedAvatarViewModel": {
          "avatar": {"avatarViewModel": {"image": {"sources": [{"url": "https://yt3.ggpht.com/avatar=s68", "width": 68, "height": 68}]}}},
          "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"browseEndpoint": {"browseId": "UCchannel0000000000000001"}}}}}
        }},
        "metadata": {"contentMetadataViewModel": {"metadataRows": [
          {"metadataParts": [{"text": {"content": "\#(channel)"}}]},
          {"metadataParts": [\#(parts)]}
        ]}}
      }}
    }
    """#)
}

private func parseLockup(_ json: JSON) -> Video? { VideoParser.parse(key: "lockupViewModel", json) }

private let videoRenderer = #"""
{
  "videoId": "vid00000002",
  "title": {"runs": [{"text": "Search "}, {"text": "result"}]},
  "ownerText": {"runs": [{"text": "Owner Channel", "navigationEndpoint": {"browseEndpoint": {"browseId": "UCowner000000000000000001"}}}]},
  "longBylineText": {"runs": [{"text": "Byline Channel"}]},
  "lengthText": {"simpleText": "1:02:03"},
  "viewCountText": {"simpleText": "2,345 views"},
  "shortViewCountText": {"simpleText": "2.3K views"},
  "publishedTimeText": {"simpleText": "4 weeks ago"},
  "thumbnail": {"thumbnails": [
    {"url": "https://i.ytimg.com/vi/vid00000002/a.jpg", "width": 360, "height": 202},
    {"url": "https://i.ytimg.com/vi/vid00000002/b.jpg", "width": 720, "height": 404}
  ]},
  "channelThumbnailSupportedRenderers": {"channelThumbnailWithLinkRenderer": {"thumbnail": {"thumbnails": [{"url": "//yt3.ggpht.com/owner"}]}}},
  "thumbnailOverlays": [
    {"thumbnailOverlayResumePlaybackRenderer": {"percentDurationWatched": 40}},
    {"thumbnailOverlayTimeStatusRenderer": {"style": "DEFAULT"}}
  ],
  "menu": {"menuRenderer": {"items": [
    {"menuServiceItemRenderer": {"text": {"runs": [{"text": "Not interested"}]}, "serviceEndpoint": {"feedbackEndpoint": {"feedbackToken": "NI_TOKEN"}}}},
    {"menuServiceItemRenderer": {"text": {"runs": [{"text": "Don’t recommend channel"}]}, "serviceEndpoint": {"feedbackEndpoint": {"feedbackToken": "DR_TOKEN"}}}},
    {"menuServiceItemRenderer": {"text": {"runs": [{"text": "Report"}]}, "serviceEndpoint": {"feedbackEndpoint": {"feedbackToken": "REPORT_TOKEN"}}}}
  ]}}
}
"""#

private func renderer(_ edit: (inout [String: JSON]) -> Void) -> JSON {
    guard case .object(var o) = J(videoRenderer) else { fatalError() }
    edit(&o)
    return .object(o)
}

// MARK: - videoRenderer

@Suite struct VideoRendererTests {
    @Test func readsEveryField() throws {
        let v = try #require(VideoParser.parse(key: "videoRenderer", J(videoRenderer)))
        #expect(v.id == "vid00000002")
        #expect(v.title == "Search result")
        #expect(v.kind == .video)
        #expect(v.channelName == "Owner Channel")
        #expect(v.channelId == "UCowner000000000000000001")
        #expect(v.channelAvatar == URL(string: "https://yt3.ggpht.com/owner"))
        #expect(v.duration == "1:02:03")
        #expect(v.viewCount == "2,345 views")
        #expect(v.published == "4 weeks ago")
        #expect(v.thumbnails == [
            Thumbnail(url: URL(string: "https://i.ytimg.com/vi/vid00000002/a.jpg")!, width: 360, height: 202),
            Thumbnail(url: URL(string: "https://i.ytimg.com/vi/vid00000002/b.jpg")!, width: 720, height: 404),
        ])
        #expect(v.watchedFraction == 0.4)
        #expect(v.isMembersOnly == false)
        #expect(v.notInterestedToken == "NI_TOKEN")
        #expect(v.dontRecommendChannelToken == "DR_TOKEN")
    }

    @Test(arguments: ["videoRenderer", "gridVideoRenderer", "compactVideoRenderer", "playlistVideoRenderer"])
    func everyRendererVariantParses(_ key: String) {
        #expect(VideoParser.parse(key: key, J(videoRenderer))?.id == "vid00000002")
    }

    @Test func unknownKeysAreNotVideos() {
        #expect(VideoParser.parse(key: "channelRenderer", J(videoRenderer)) == nil)
        #expect(VideoParser.parse(key: "", J(videoRenderer)) == nil)
    }

    @Test func needsAnIdAndATitle() {
        #expect(VideoParser.parse(key: "videoRenderer", renderer { $0["videoId"] = nil }) == nil)
        #expect(VideoParser.parse(key: "videoRenderer", renderer { $0["title"] = nil }) == nil)
        #expect(VideoParser.parse(key: "videoRenderer", renderer { $0["title"] = ["runs": []] }) == nil)
        #expect(VideoParser.parse(key: "videoRenderer", J("null")) == nil)
        #expect(VideoParser.parse(key: "videoRenderer", J("[]")) == nil)
    }

    @Test func headlineStandsInForAMissingTitle() {
        let v = VideoParser.parse(key: "videoRenderer", renderer { $0["title"] = nil; $0["headline"] = ["simpleText": "Headline"] })
        #expect(v?.title == "Headline")
    }

    @Test func channelFallsBackThroughTheBylines() {
        let long = VideoParser.parse(key: "videoRenderer", renderer { $0["ownerText"] = nil })
        #expect(long?.channelName == "Byline Channel")
        let short = VideoParser.parse(key: "videoRenderer", renderer {
            $0["ownerText"] = nil; $0["longBylineText"] = nil
            $0["shortBylineText"] = ["runs": [["text": "Short Byline"]]]
        })
        #expect(short?.channelName == "Short Byline")
        let none = VideoParser.parse(key: "videoRenderer", renderer { $0["ownerText"] = nil; $0["longBylineText"] = nil })
        #expect(none?.channelName == nil)
        #expect(none?.channelId == nil)
    }

    @Test func shortViewCountStandsInForTheFullOne() {
        let v = VideoParser.parse(key: "videoRenderer", renderer { $0["viewCountText"] = nil })
        #expect(v?.viewCount == "2.3K views")
    }

    @Test func liveFromBadge() {
        let v = VideoParser.parse(key: "videoRenderer", renderer {
            $0["badges"] = [["metadataBadgeRenderer": ["style": "BADGE_STYLE_TYPE_LIVE_NOW"]]]
        })
        #expect(v?.kind == .live)
    }

    @Test func liveFromOverlay() {
        let v = VideoParser.parse(key: "videoRenderer", renderer {
            $0["thumbnailOverlays"] = [["thumbnailOverlayTimeStatusRenderer": ["style": "LIVE"]]]
        })
        #expect(v?.kind == .live)
    }

    @Test func liveFromWatchingCountWhenThereIsNoLength() {
        let v = VideoParser.parse(key: "videoRenderer", renderer {
            $0["lengthText"] = nil; $0["viewCountText"] = ["runs": [["text": "1,234"], ["text": " watching"]]]
        })
        #expect(v?.kind == .live)
        #expect(v?.viewCount == "1,234 watching")
    }

    /// A finished video whose view text mentions "watching" is still a video: it has a length.
    @Test func aVideoWithALengthIsNotLive() {
        let v = VideoParser.parse(key: "videoRenderer", renderer {
            $0["viewCountText"] = ["simpleText": "12 watching"]
        })
        #expect(v?.kind == .video)
    }

    @Test func upcomingFromEventDataOrOverlay() {
        let event = VideoParser.parse(key: "videoRenderer", renderer { $0["upcomingEventData"] = ["startTime": "1700000000"] })
        #expect(event?.kind == .upcoming)
        let overlay = VideoParser.parse(key: "videoRenderer", renderer {
            $0["thumbnailOverlays"] = [["thumbnailOverlayTimeStatusRenderer": ["style": "UPCOMING"]]]
        })
        #expect(overlay?.kind == .upcoming)
    }

    @Test func shortFromOverlay() {
        let v = VideoParser.parse(key: "videoRenderer", renderer {
            $0["thumbnailOverlays"] = [["thumbnailOverlayTimeStatusRenderer": ["style": "SHORTS"]]]
        })
        #expect(v?.kind == .short)
    }

    @Test func liveWinsOverUpcoming() {
        let v = VideoParser.parse(key: "videoRenderer", renderer {
            $0["upcomingEventData"] = ["startTime": "1700000000"]
            $0["badges"] = [["metadataBadgeRenderer": ["style": "BADGE_STYLE_TYPE_LIVE_NOW"]]]
        })
        #expect(v?.kind == .live)
    }

    @Test func membersOnlyBadge() {
        let v = VideoParser.parse(key: "videoRenderer", renderer {
            $0["badges"] = [["metadataBadgeRenderer": ["style": "BADGE_STYLE_TYPE_VERIFIED"]],
                            ["metadataBadgeRenderer": ["style": "BADGE_STYLE_TYPE_MEMBERS_ONLY"]]]
        })
        #expect(v?.isMembersOnly == true)
    }

    @Test func watchedFractionIsAZeroToOneFraction() {
        func fraction(_ percent: JSON) -> Double? {
            VideoParser.parse(key: "videoRenderer", renderer {
                $0["thumbnailOverlays"] = [["thumbnailOverlayResumePlaybackRenderer": ["percentDurationWatched": percent]]]
            })?.watchedFraction
        }
        #expect(fraction(100) == 1)
        #expect(fraction(0) == 0)
        #expect(fraction("25") == 0.25)
        let none = VideoParser.parse(key: "videoRenderer", renderer { $0["thumbnailOverlays"] = nil })
        #expect(none?.watchedFraction == nil)
    }

    @Test func feedbackNeedsATokenAndAKnownTitle() {
        let v = VideoParser.parse(key: "videoRenderer", renderer {
            $0["menu"] = J(#"""
            {"menuRenderer": {"items": [
              {"menuServiceItemRenderer": {"text": {"simpleText": "Not interested"}}},
              {"menuServiceItemRenderer": {"text": {"simpleText": "Don't recommend channel"}, "serviceEndpoint": {"feedbackEndpoint": {"feedbackToken": "ASCII_APOSTROPHE"}}}}
            ]}}
            """#)
        })
        #expect(v?.notInterestedToken == nil)
        #expect(v?.dontRecommendChannelToken == "ASCII_APOSTROPHE")
    }
}

// MARK: - lockupViewModel

@Suite struct LockupTests {
    @Test func readsEveryField() throws {
        let v = try #require(parseLockup(lockup()))
        #expect(v.id == "vid00000001")
        #expect(v.title == "A title")
        #expect(v.kind == .video)
        #expect(v.channelName == "Some Channel")
        #expect(v.channelId == "UCchannel0000000000000001")
        #expect(v.channelAvatar == URL(string: "https://yt3.ggpht.com/avatar=s68"))
        #expect(v.duration == "12:04")
        #expect(v.viewCount == "1.2M views")
        #expect(v.published == "3 days ago")
        #expect(v.thumbnails.map(\.width) == [720, 168])
        #expect(v.thumbnails.last?.url == URL(string: "https://i.ytimg.com/vi/vid00000001/small.jpg"))
        #expect(v.watchedFraction == nil)
        #expect(v.isMembersOnly == false)
    }

    @Test func aMissingContentTypeCountsAsAVideo() {
        #expect(parseLockup(lockup(type: nil))?.id == "vid00000001")
    }

    @Test(arguments: ["LOCKUP_CONTENT_TYPE_PLAYLIST", "LOCKUP_CONTENT_TYPE_CHANNEL", "LOCKUP_CONTENT_TYPE_PODCAST", "LOCKUP_CONTENT_TYPE_ALBUM"])
    func otherContentTypesAreNotVideos(_ type: String) {
        #expect(parseLockup(lockup(type: type)) == nil)
    }

    @Test func needsAnIdAndATitle() {
        guard case .object(var o) = lockup() else { return }
        o["contentId"] = nil
        #expect(parseLockup(.object(o)) == nil)
        guard case .object(var p) = lockup() else { return }
        p["metadata"] = nil
        #expect(parseLockup(.object(p)) == nil)
    }

    @Test func viewsAndAgeAreFoundInEitherOrder() {
        let v = parseLockup(lockup(secondRow: ["2 hours ago", "950 views"]))
        #expect(v?.viewCount == "950 views")
        #expect(v?.published == "2 hours ago")
    }

    @Test(arguments: ["Streamed 2 days ago", "Premieres 12/1/26, 9:00 AM", "Scheduled for 12/1/26", "1 year ago"])
    func recognisesEveryKindOfDate(_ text: String) {
        #expect(parseLockup(lockup(secondRow: ["10 views", text]))?.published == text)
    }

    @Test func liveFromWatchingCount() {
        let v = parseLockup(lockup(secondRow: ["3.4K watching"], badges: #"[{"thumbnailBadgeViewModel":{"text":"LIVE","badgeStyle":"THUMBNAIL_OVERLAY_BADGE_STYLE_LIVE"}}]"#))
        #expect(v?.kind == .live)
        #expect(v?.viewCount == "3.4K watching")
        #expect(v?.duration == nil)
        #expect(v?.channelName == "Some Channel")
    }

    @Test func liveFromBadgeStyleAlone() {
        let v = parseLockup(lockup(secondRow: [], badges: #"[{"thumbnailBadgeViewModel":{"text":"EN VIVO","badgeStyle":"THUMBNAIL_OVERLAY_BADGE_STYLE_LIVE"}}]"#))
        #expect(v?.kind == .live)
    }

    @Test func upcomingFromBadge() {
        let v = parseLockup(lockup(secondRow: ["Scheduled for 12/1/26"], badges: #"[{"thumbnailBadgeViewModel":{"text":"UPCOMING","badgeStyle":"THUMBNAIL_OVERLAY_BADGE_STYLE_DEFAULT"}}]"#))
        #expect(v?.kind == .upcoming)
        #expect(v?.duration == nil)
    }

    @Test func aLiveStreamNeverShowsADuration() {
        let v = parseLockup(lockup(secondRow: ["9 watching"], badges: #"[{"thumbnailBadgeViewModel":{"text":"1:00:00"}}]"#))
        #expect(v?.kind == .live)
        #expect(v?.duration == nil)
    }

    @Test func durationIsTheBadgeThatLooksLikeATime() {
        let v = parseLockup(lockup(badges: #"[{"thumbnailBadgeViewModel":{"text":"4K"}},{"thumbnailBadgeViewModel":{"text":"1:23:45"}}]"#))
        #expect(v?.duration == "1:23:45")
    }

    @Test func watchedProgressComesFromTheThumbnailOverlay() {
        guard case .object(var o) = lockup() else { return }
        o["contentImage"] = J(#"{"thumbnailViewModel":{"image":{"sources":[]},"overlays":[{"thumbnailBottomOverlayViewModel":{"progressBar":{"thumbnailOverlayProgressBarViewModel":{"startPercent":62}}}}]}}"#)
        #expect(parseLockup(.object(o))?.watchedFraction == 0.62)
    }

    @Test func membersOnlyFromARowBadge() {
        guard case .object(var o) = lockup() else { return }
        o["metadata"] = J(#"""
        {"lockupMetadataViewModel": {"title": {"content": "T"}, "metadata": {"contentMetadataViewModel": {"metadataRows": [
          {"metadataParts": [{"text": {"content": "Channel"}}]},
          {"badges": [{"badgeViewModel": {"badgeStyle": "BADGE_MEMBERS_ONLY", "badgeText": "Members only"}}]}
        ]}}}}
        """#)
        #expect(parseLockup(.object(o))?.isMembersOnly == true)
    }

    @Test func feedbackTokensComeFromTheMenuSheet() {
        guard case .object(var o) = lockup() else { return }
        guard case .object(var meta) = o["metadata"]!["lockupMetadataViewModel"] else { return }
        meta["menuButton"] = J(#"""
        {"buttonViewModel": {"onTap": {"innertubeCommand": {"showSheetCommand": {"panelLoadingStrategy": {"inlineContent": {"sheetViewModel": {"content": {"listViewModel": {"listItems": [
          {"listItemViewModel": {"title": {"content": "Add to queue"}}},
          {"listItemViewModel": {"title": {"content": "Not interested"}, "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"feedbackEndpoint": {"feedbackToken": "NI"}}}}}}},
          {"listItemViewModel": {"title": {"content": "Don't recommend channel"}, "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"feedbackEndpoint": {"feedbackToken": "DR"}}}}}}}
        ]}}}}}}}}}}
        """#)
        o["metadata"] = ["lockupMetadataViewModel": .object(meta)]
        let v = parseLockup(.object(o))
        #expect(v?.notInterestedToken == "NI")
        #expect(v?.dontRecommendChannelToken == "DR")
    }

    /// The accessibility label is what says "views" when the visible text is only a number.
    @Test func aBareCountGetsItsUnitFromTheAccessibilityLabel() {
        guard case .object(var o) = lockup() else { return }
        o["metadata"] = J(#"""
        {"lockupMetadataViewModel": {"title": {"content": "T"}, "metadata": {"contentMetadataViewModel": {"metadataRows": [
          {"metadataParts": [{"text": {"content": "Channel"}}]},
          {"metadataParts": [{"text": {"content": "1.2M"}, "accessibilityLabel": "1.2 million views"}]}
        ]}}}}
        """#)
        #expect(parseLockup(.object(o))?.viewCount == "1.2M views")
    }

    // MARK: Channel names that look like metadata

    /// Parts are classified by the words they contain. A channel's name is not metadata,
    /// whatever words are in it.
    @Test(arguments: ["IGN Reviews", "Interview Magazine", "Skyview Aviation", "The Viewers Club"])
    func aChannelNamedLikeAViewCountIsStillTheChannel(_ name: String) throws {
        let v = try #require(parseLockup(lockup(channel: name)))
        #expect(v.channelName == name)
        #expect(v.viewCount == "1.2M views")
        #expect(v.published == "3 days ago")
    }

    @Test(arguments: ["Chicago Fire", "Dragon Ball Official", "Santiago Travels", "Lagom Kitchen Imago"])
    func aChannelNamedLikeADateIsStillTheChannel(_ name: String) throws {
        let v = try #require(parseLockup(lockup(channel: name)))
        #expect(v.channelName == name)
        #expect(v.published == "3 days ago")
    }

    @Test(arguments: ["Birdwatching HQ", "Trainwatching UK", "Watching Paint Dry"])
    func aChannelNamedLikeALiveCountDoesNotMakeTheVideoLive(_ name: String) throws {
        let v = try #require(parseLockup(lockup(channel: name)))
        #expect(v.kind == .video)
        #expect(v.channelName == name)
        #expect(v.viewCount == "1.2M views")
        #expect(v.duration == "12:04")
    }

    @Test(arguments: ["Premiere Pro Tips", "Streamed Gaming", "Scheduled Chaos"])
    func aChannelNamedLikeAPremiereIsStillTheChannel(_ name: String) throws {
        let v = try #require(parseLockup(lockup(channel: name)))
        #expect(v.channelName == name)
        #expect(v.published == "3 days ago")
    }
}

// MARK: - Shorts

@Suite struct ShortsItemTests {
    @Test func shortsLockup() throws {
        let v = try #require(VideoParser.parse(key: "shortsLockupViewModel", J(#"""
        {
          "onTap": {"innertubeCommand": {"reelWatchEndpoint": {"videoId": "short000001"}}},
          "overlayMetadata": {"primaryText": {"content": "A short"}, "secondaryText": {"content": "1.1M views"}},
          "thumbnail": {"sources": [{"url": "https://i.ytimg.com/vi/short000001/frame0.jpg", "width": 405, "height": 720}]}
        }
        """#)))
        #expect(v.id == "short000001")
        #expect(v.title == "A short")
        #expect(v.kind == .short)
        #expect(v.viewCount == "1.1M views")
        #expect(v.thumbnails.count == 1)
        #expect(v.duration == nil)
    }

    @Test func shortsLockupFindsItsIdWhereverTheEndpointIs() {
        let v = VideoParser.parse(key: "shortsLockupViewModel", J(#"""
        {"inlinePlayerData": {"onVisible": {"innertubeCommand": {"reelWatchEndpoint": {"videoId": "short000002"}}}},
         "overlayMetadata": {"primaryText": {"content": "Nested"}}}
        """#))
        #expect(v?.id == "short000002")
    }

    @Test func shortsLockupPrefersTheNewerThumbnailLocation() {
        let v = VideoParser.parse(key: "shortsLockupViewModel", J(#"""
        {"onTap": {"innertubeCommand": {"reelWatchEndpoint": {"videoId": "short000003"}}},
         "overlayMetadata": {"primaryText": {"content": "T"}},
         "thumbnailViewModel": {"thumbnailViewModel": {"image": {"sources": [{"url": "https://i.ytimg.com/new.jpg", "width": 1, "height": 1}]}}},
         "thumbnail": {"sources": [{"url": "https://i.ytimg.com/old.jpg", "width": 1, "height": 1}]}}
        """#))
        #expect(v?.thumbnails.map(\.url.lastPathComponent) == ["new.jpg"])
    }

    @Test func shortsLockupNeedsIdAndTitle() {
        #expect(VideoParser.parse(key: "shortsLockupViewModel", J(#"{"overlayMetadata":{"primaryText":{"content":"T"}}}"#)) == nil)
        #expect(VideoParser.parse(key: "shortsLockupViewModel", J(#"{"onTap":{"innertubeCommand":{"reelWatchEndpoint":{"videoId":"x"}}}}"#)) == nil)
    }

    @Test func reelItem() throws {
        let v = try #require(VideoParser.parse(key: "reelItemRenderer", J(#"""
        {"videoId": "reel0000001", "headline": {"simpleText": "A reel"}, "viewCountText": {"simpleText": "5K views"},
         "thumbnail": {"thumbnails": [{"url": "https://i.ytimg.com/r.jpg", "width": 405, "height": 720}]}}
        """#)))
        #expect(v.id == "reel0000001")
        #expect(v.title == "A reel")
        #expect(v.kind == .short)
        #expect(v.viewCount == "5K views")
    }
}

// MARK: - Tree walk

@Suite struct VideoTreeTests {
    private func item(_ id: String) -> String {
        #"{"videoRenderer":{"videoId":"\#(id)","title":{"simpleText":"\#(id)"}}}"#
    }

    @Test func findsVideosAtAnyDepthInArrayOrder() {
        let json = J(#"""
        {"contents": {"sectionListRenderer": {"contents": [
          {"itemSectionRenderer": {"contents": [\#(item("a")), \#(item("b"))]}},
          {"richItemRenderer": {"content": \#(item("c"))}},
          {"shelf": {"deep": {"deeper": [[\#(item("d"))]]}}}
        ]}}}
        """#)
        #expect(VideoParser.videos(in: json).map(\.id) == ["a", "b", "c", "d"])
    }

    @Test func mixesAllThreeItemFormats() {
        let json = J(#"""
        [\#(item("a")),
         {"lockupViewModel": {"contentId": "b", "metadata": {"lockupMetadataViewModel": {"title": {"content": "B"}}}}},
         {"shortsLockupViewModel": {"onTap": {"innertubeCommand": {"reelWatchEndpoint": {"videoId": "c"}}}, "overlayMetadata": {"primaryText": {"content": "C"}}}},
         {"reelItemRenderer": {"videoId": "d", "headline": {"simpleText": "D"}}}]
        """#)
        let videos = VideoParser.videos(in: json)
        #expect(videos.map(\.id) == ["a", "b", "c", "d"])
        #expect(videos.map(\.kind) == [.video, .video, .short, .short])
    }

    @Test func keepsTheFirstOfADuplicatedVideo() {
        let json = J(#"""
        [{"videoRenderer":{"videoId":"a","title":{"simpleText":"first"}}}, \#(item("b")),
         {"videoRenderer":{"videoId":"a","title":{"simpleText":"second"}}}]
        """#)
        let videos = VideoParser.videos(in: json)
        #expect(videos.map(\.id) == ["a", "b"])
        #expect(videos.first?.title == "first")
    }

    /// A card's own menus and endpoints mention other videos; those are not feed items.
    @Test func doesNotLookInsideAVideoForMoreVideos() {
        let json = J(#"""
        [{"videoRenderer": {"videoId": "outer", "title": {"simpleText": "Outer"},
          "menu": {"items": [\#(item("inner"))]},
          "richThumbnail": {"lockupViewModel": {"contentId": "inner2", "metadata": {"lockupMetadataViewModel": {"title": {"content": "x"}}}}}}}]
        """#)
        #expect(VideoParser.videos(in: json).map(\.id) == ["outer"])
    }

    @Test func unparseableItemsAreSkippedNotFatal() {
        let json = J(#"[{"videoRenderer":{"title":{"simpleText":"no id"}}}, \#(item("ok")), {"lockupViewModel":"not an object"}]"#)
        #expect(VideoParser.videos(in: json).map(\.id) == ["ok"])
    }

    @Test func skipsPromotionContainersOnlyWhenAsked() {
        let json = J(#"""
        {"contents": [
          {"richSectionRenderer": {"content": {"brandVideoShelfRenderer": {"content": [\#(item("promo"))]}}}},
          {"adSlotRenderer": {"fulfillmentContent": {"x": \#(item("ad"))}}},
          \#(item("real"))
        ]}
        """#)
        #expect(VideoParser.videos(in: json, skipping: VideoParser.promotionKeys).map(\.id) == ["real"])
        #expect(Set(VideoParser.videos(in: json).map(\.id)) == ["promo", "ad", "real"])
    }

    /// A promotion that also appears as an ordinary recommendation is still shown once.
    @Test func aSkippedPromotionDoesNotHideTheSameVideoElsewhere() {
        let json = J(#"[{"adSlotRenderer": \#(item("a"))}, \#(item("a"))]"#)
        #expect(VideoParser.videos(in: json, skipping: VideoParser.promotionKeys).map(\.id) == ["a"])
    }

    @Test func emptyAndScalarInputsYieldNoVideos() {
        #expect(VideoParser.videos(in: .null).isEmpty)
        #expect(VideoParser.videos(in: J("[]")).isEmpty)
        #expect(VideoParser.videos(in: J(#""videoRenderer""#)).isEmpty)
    }

    @Test func continuationTokensInArrayOrder() {
        let json = J(#"""
        {"a": [
          {"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "T1"}}}},
          {"continuationItemRenderer": {"button": {"buttonRenderer": {"command": {"continuationCommand": {"token": "T2"}}}}}},
          {"continuationItemRenderer": {"trigger": "no token here"}}
        ]}
        """#)
        #expect(VideoParser.continuations(in: json) == ["T1", "T2"])
        #expect(VideoParser.continuations(in: J("{}")).isEmpty)
    }
}

// MARK: - Helpers

@Suite struct VideoHelperTests {
    @Test func urlAddsASchemeToProtocolRelativeLinks() {
        #expect(VideoParser.url("//i.ytimg.com/a.jpg") == URL(string: "https://i.ytimg.com/a.jpg"))
        #expect(VideoParser.url("https://i.ytimg.com/a.jpg") == URL(string: "https://i.ytimg.com/a.jpg"))
        #expect(VideoParser.url(nil) == nil)
        #expect(VideoParser.url("") == nil)
    }

    @Test func thumbnailsDropEntriesWithoutAUrl() {
        let list = J(#"[{"url":"https://a/1.jpg","width":120,"height":90},{"width":320,"height":180},{"url":"","width":1,"height":1},{"url":"https://a/2.jpg"}]"#)
        #expect(VideoParser.thumbnails(list) == [
            Thumbnail(url: URL(string: "https://a/1.jpg")!, width: 120, height: 90),
            Thumbnail(url: URL(string: "https://a/2.jpg")!, width: 0, height: 0),
        ])
        #expect(VideoParser.thumbnails(.null).isEmpty)
    }

    private func video(_ widths: [Int]) -> Video {
        Video(id: "abc", title: "t", thumbnails: widths.map {
            Thumbnail(url: URL(string: "https://t/\($0).jpg")!, width: $0, height: $0 * 9 / 16)
        })
    }

    @Test func thumbnailPicksTheSmallestThatIsWideEnough() {
        let v = video([1280, 320, 640])
        #expect(v.thumbnail(minWidth: 1).lastPathComponent == "320.jpg")
        #expect(v.thumbnail(minWidth: 320).lastPathComponent == "320.jpg")
        #expect(v.thumbnail(minWidth: 321).lastPathComponent == "640.jpg")
        #expect(v.thumbnail(minWidth: 1280).lastPathComponent == "1280.jpg")
    }

    @Test func thumbnailFallsBackToTheLargestThenToYouTubesDefault() {
        #expect(video([320, 640]).thumbnail(minWidth: 4000).lastPathComponent == "640.jpg")
        #expect(video([]).thumbnail(minWidth: 300) == URL(string: "https://i.ytimg.com/vi/abc/mqdefault.jpg"))
    }

    @Test func durationSeconds() {
        func seconds(_ d: String?) -> Double? { Video(id: "a", title: "t", duration: d).durationSeconds }
        #expect(seconds("12:04") == 724)
        #expect(seconds("1:02:03") == 3723)
        #expect(seconds("0:09") == 9)
        #expect(seconds("45") == 45)
        #expect(seconds(nil) == nil)
        #expect(seconds("") == nil)
        #expect(seconds("LIVE") == nil)
        #expect(seconds("1:2:3:4") == nil)
    }

    /// A part that is not a number makes the whole length unknown; dropping it would turn
    /// "1:xx:30" into 1 min 30 s and resume the video in the wrong place.
    @Test(arguments: ["1:xx:30", "12:ab", "1:02:03 left", "SHORTS 0:30"])
    func durationSecondsRejectsAPartlyNumericLength(_ text: String) {
        #expect(Video(id: "a", title: "t", duration: text).durationSeconds == nil)
    }
}

// MARK: - The list's own continuation

@Suite struct ListContinuationTests {
    private func item(_ id: String) -> String { #"{"richItemRenderer":{"content":{"videoRenderer":{"videoId":"\#(id)","title":{"simpleText":"\#(id)"}}}}}"# }
    private func more(_ token: String) -> String { #"{"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"\#(token)"}}}}"# }

    /// A channel page: the grid's token, and another one for the About panel that comes later
    /// in the response. Taking the last one stopped a channel's videos after the first page.
    @Test func aChannelPageGivesTheGridsTokenNotTheAboutPanels() {
        let json = J(#"""
        {"contents": {"twoColumnBrowseResultsRenderer": {"tabs": [{"tabRenderer": {"content": {"richGridRenderer": {"contents": [
            \#(item("a")), \#(item("b")), \#(item("c")), \#(more("GRID"))]}}}}]}},
         "header": {"pageHeaderRenderer": {"content": {"pageHeaderViewModel": {"description": {"engagementPanel": {"sectionListRenderer": {"contents": [
            {"itemSectionRenderer": {"contents": [\#(more("ABOUT"))]}}]}}}}}}},
         "onResponseReceivedActions": [{"x": {"sectionListRenderer": {"contents": [{"itemSectionRenderer": {"contents": [\#(more("ABOUT2"))]}}]}}}]}
        """#)
        #expect(VideoParser.listContinuation(in: json) == "GRID")
        // The old rule, for the record.
        #expect(VideoParser.continuations(in: json).last != "GRID")
    }

    @Test func aContinuationResponseGivesTheNextToken() {
        let json = J(#"{"onResponseReceivedActions": [{"appendContinuationItemsAction": {"continuationItems": [\#(item("d")), \#(item("e")), \#(more("NEXT"))]}}]}"#)
        #expect(VideoParser.listContinuation(in: json) == "NEXT")
    }

    @Test func theLastPageHasNoToken() {
        let json = J(#"{"onResponseReceivedActions": [{"appendContinuationItemsAction": {"continuationItems": [\#(item("y")), \#(item("z"))]}}]}"#)
        #expect(VideoParser.listContinuation(in: json) == nil)
        #expect(VideoParser.listContinuation(in: J("{}")) == nil)
    }

    @Test func aTokenInsideAButtonIsFound() {
        let json = J(#"[\#(item("a")), {"continuationItemRenderer": {"button": {"buttonRenderer": {"command": {"continuationCommand": {"token": "BUTTON"}}}}}}]"#)
        #expect(VideoParser.listContinuation(in: json) == "BUTTON")
    }

    /// A page whose only continuation stands alone (a list that has not loaded any item yet).
    @Test func aLoneContinuationIsStillUsed() {
        #expect(VideoParser.listContinuation(in: J(#"{"contents": [\#(more("ONLY"))]}"#)) == "ONLY")
    }

    @Test func aContinuationWithoutATokenIsNotChosen() {
        let json = J(#"{"a": [\#(item("a")), \#(item("b")), {"continuationItemRenderer": {"trigger": "x"}}], "b": [\#(more("REAL"))]}"#)
        #expect(VideoParser.listContinuation(in: json) == "REAL")
    }
}

// MARK: - Card thumbnails

@Suite struct CardThumbnailTests {
    private func video(_ widths: [Int], kind: Video.Kind = .video) -> Video {
        Video(id: "abc", title: "t", kind: kind, thumbnails: widths.map {
            Thumbnail(url: URL(string: "https://t/\($0).jpg")!, width: $0, height: $0 * 9 / 16)
        })
    }

    /// History and Watch Later list 336 pixels at most; a card must not stretch that.
    @Test func smallListedThumbnailsAreReplacedByTheLargeFile() {
        let choice = video([168, 196, 246, 336]).cardThumbnail(minWidth: 480)
        #expect(choice.url == URL(string: "https://i.ytimg.com/vi/abc/hq720.jpg"))
        #expect(choice.fallback?.lastPathComponent == "336.jpg")
    }

    @Test func aLargeEnoughListedThumbnailIsUsedAsItIs() {
        let choice = video([168, 336, 720]).cardThumbnail(minWidth: 480)
        #expect(choice.url.lastPathComponent == "720.jpg")
        #expect(choice.fallback == nil)
        #expect(video([480]).cardThumbnail(minWidth: 480).url.lastPathComponent == "480.jpg")
    }

    @Test func aVideoWithNoListedThumbnailStillGetsOne() {
        let choice = video([]).cardThumbnail(minWidth: 480)
        #expect(choice.url == URL(string: "https://i.ytimg.com/vi/abc/hq720.jpg"))
        #expect(choice.fallback == URL(string: "https://i.ytimg.com/vi/abc/mqdefault.jpg"))
    }

    /// The large file is 16:9; a Short's own vertical frame is the right picture for it.
    @Test func shortsKeepTheirListedThumbnail() {
        let choice = video([405], kind: .short).cardThumbnail(minWidth: 480)
        #expect(choice.url.lastPathComponent == "405.jpg")
        #expect(choice.fallback == nil)
    }
}
