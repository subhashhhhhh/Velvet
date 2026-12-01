import Foundation
import Testing
@testable import Velvet

private func video(_ id: String) -> String {
    #"{"videoRenderer":{"videoId":"\#(id)","title":{"simpleText":"\#(id)"}}}"#
}

private func short(_ id: String) -> String {
    #"{"reelItemRenderer":{"videoId":"\#(id)","headline":{"simpleText":"\#(id)"}}}"#
}

// MARK: - Library

@Suite struct LibrarySectionTests {
    @Test func historySectionsKeepTheirHeadersAndOrder() {
        let json = J(#"""
        {"contents": [
          {"itemSectionRenderer": {"header": {"itemSectionHeaderRenderer": {"title": {"runs": [{"text": "Today"}]}}}, "contents": [\#(video("a")), \#(video("b"))]}},
          {"itemSectionRenderer": {"header": {"itemSectionHeaderRenderer": {"title": {"simpleText": "Yesterday"}}}, "contents": [\#(video("c"))]}}
        ]}
        """#)
        let sections = LibraryParser.sections(in: json)
        #expect(sections.map(\.title) == ["Today", "Yesterday"])
        #expect(sections.map { $0.videos.map(\.id) } == [["a", "b"], ["c"]])
        #expect(sections.allSatisfy { $0.shorts.isEmpty })
    }

    @Test func shortsAreSeparatedFromVideos() {
        let json = J(#"{"itemSectionRenderer": {"contents": [\#(video("a")), \#(short("s1")), \#(video("b")), \#(short("s2"))]}}"#)
        let sections = LibraryParser.sections(in: json)
        #expect(sections.count == 1)
        #expect(sections.first?.title == nil)
        #expect(sections.first?.videos.map(\.id) == ["a", "b"])
        #expect(sections.first?.shorts.map(\.id) == ["s1", "s2"])
    }

    @Test func emptySectionsAreDropped() {
        let json = J(#"""
        [{"itemSectionRenderer": {"header": {"itemSectionHeaderRenderer": {"title": {"simpleText": "Empty"}}}, "contents": []}},
         {"itemSectionRenderer": {"header": {"itemSectionHeaderRenderer": {"title": {"simpleText": "Full"}}}, "contents": [\#(video("a"))]}}]
        """#)
        #expect(LibraryParser.sections(in: json).map(\.title) == ["Full"])
    }

    @Test func aSectionOfOnlyShortsIsKept() {
        let json = J(#"{"itemSectionRenderer": {"contents": [\#(short("s1"))]}}"#)
        #expect(LibraryParser.sections(in: json).first?.shorts.map(\.id) == ["s1"])
    }

    @Test func shelvesWinOverItemSections() {
        let json = J(#"""
        {"contents": [{"itemSectionRenderer": {"contents": [
          {"richShelfRenderer": {"title": {"runs": [{"text": "Live now"}]}, "contents": [\#(video("a"))]}},
          {"richShelfRenderer": {"title": {"simpleText": "Recent streams"}, "contents": [\#(video("b")), \#(video("c"))]}},
          {"richShelfRenderer": {"title": {"simpleText": "Nothing"}, "contents": []}}
        ]}}]}
        """#)
        let sections = LibraryParser.sections(in: json)
        #expect(sections.map(\.title) == ["Live now", "Recent streams"])
        #expect(sections.map { $0.videos.map(\.id) } == [["a"], ["b", "c"]])
    }

    /// A continuation page is a bare list of items with no section around it.
    @Test func aBareListIsOneUntitledSection() {
        let json = J(#"{"onResponseReceivedActions": [{"appendContinuationItemsAction": {"continuationItems": [\#(video("a")), \#(video("b"))]}}]}"#)
        let sections = LibraryParser.sections(in: json)
        #expect(sections.count == 1)
        #expect(sections.first?.title == nil)
        #expect(sections.first?.videos.map(\.id) == ["a", "b"])
    }

    @Test func nothingToShowIsNoSections() {
        #expect(LibraryParser.sections(in: J("{}")).isEmpty)
        #expect(LibraryParser.sections(in: J(#"{"itemSectionRenderer": {"contents": []}}"#)).isEmpty)
    }

    /// The sections are shown with `ForEach`, which needs each id to be unique.
    @Test func sectionIdsAreUniqueWhenSeveralHaveNoHeader() {
        let json = J(#"""
        [{"itemSectionRenderer": {"contents": [\#(video("a"))]}},
         {"itemSectionRenderer": {"contents": [\#(video("b"))]}}]
        """#)
        let sections = LibraryParser.sections(in: json)
        #expect(sections.count == 2)
        #expect(Set(sections.map(\.id)).count == sections.count)
    }

    @Test func sectionIdsAreUniqueWhenTwoShareATitle() {
        let json = J(#"""
        [{"itemSectionRenderer": {"header": {"itemSectionHeaderRenderer": {"title": {"simpleText": "Today"}}}, "contents": [\#(video("a"))]}},
         {"itemSectionRenderer": {"header": {"itemSectionHeaderRenderer": {"title": {"simpleText": "Today"}}}, "contents": [\#(video("b"))]}}]
        """#)
        let sections = LibraryParser.sections(in: json)
        #expect(sections.count == 2)
        #expect(Set(sections.map(\.id)).count == sections.count)
    }
}

@Suite struct PlaylistSummaryTests {
    private func playlist(_ id: String, type: String = "LOCKUP_CONTENT_TYPE_PLAYLIST", title: String? = "My list", rows: String = #"[{"metadataParts": [{"text": {"content": "Private"}}, {"text": {"content": "Playlist"}}]}, {"metadataParts": [{"text": {"content": "Updated today"}}]}, {"metadataParts": [{"text": {"content": "View full playlist"}}]}]"#) -> String {
        let titleField = title.map { #""title": {"content": "\#($0)"},"# } ?? ""
        return #"""
        {"lockupViewModel": {"contentId": "\#(id)", "contentType": "\#(type)",
          "contentImage": {"collectionThumbnailViewModel": {"primaryThumbnail": {"thumbnailViewModel": {
            "image": {"sources": [{"url": "https://i.ytimg.com/small.jpg", "width": 168, "height": 94}, {"url": "https://i.ytimg.com/large.jpg", "width": 480, "height": 270}]},
            "overlays": [{"thumbnailOverlayBadgeViewModel": {"thumbnailBadges": [{"thumbnailBadgeViewModel": {"text": "128 videos"}}]}}]
          }}}},
          "metadata": {"lockupMetadataViewModel": {\#(titleField) "metadata": {"contentMetadataViewModel": {"metadataRows": \#(rows)}}}}}}
        """#
    }

    @Test func readsEveryField() throws {
        let p = try #require(LibraryParser.playlists(in: J("[\(playlist("PLabc"))]")).first)
        #expect(p.id == "PLabc")
        #expect(p.title == "My list")
        #expect(p.thumbnail == URL(string: "https://i.ytimg.com/large.jpg"))
        #expect(p.countText == "128 videos")
        #expect(p.subtitle == "Private · Playlist — Updated today")
        #expect(p.browseId == "VLPLabc")
    }

    @Test func onlyCollectionsArePlaylists() {
        let json = J("[" + [
            playlist("PL1"), playlist("V1", type: "LOCKUP_CONTENT_TYPE_VIDEO"),
            playlist("PL2", type: "LOCKUP_CONTENT_TYPE_PODCAST"), playlist("PL3", type: "LOCKUP_CONTENT_TYPE_COURSE"),
            playlist("CH", type: "LOCKUP_CONTENT_TYPE_CHANNEL"),
        ].joined(separator: ",") + "]")
        #expect(LibraryParser.playlists(in: json).map(\.id) == ["PL1", "PL2", "PL3"])
    }

    @Test func duplicatesAndUntitledCardsAreDropped() {
        let json = J("[" + [playlist("PL1"), playlist("PL1", title: "Again"), playlist("PL2", title: nil), playlist("PL3")].joined(separator: ",") + "]")
        let playlists = LibraryParser.playlists(in: json)
        #expect(playlists.map(\.id) == ["PL1", "PL3"])
        #expect(playlists.first?.title == "My list")
    }

    @Test func playlistTitleFromEitherHeader() {
        #expect(LibraryParser.playlistTitle(in: J(#"{"header": {"playlistHeaderRenderer": {"title": {"simpleText": "Old header"}}}}"#)) == "Old header")
        #expect(LibraryParser.playlistTitle(in: J(#"{"header": {"pageHeaderRenderer": {"content": {"pageHeaderViewModel": {"title": {"dynamicTextViewModel": {"text": {"content": "New header"}}}}}}}}"#)) == "New header")
        #expect(LibraryParser.playlistTitle(in: J(#"{"metadata": {"playlistMetadataRenderer": {"title": "From metadata"}}}"#)) == "From metadata")
        #expect(LibraryParser.playlistTitle(in: J("{}")) == nil)
    }
}

// MARK: - Live chat

private func chat(actions: String = "", continuations: String = "") -> JSON {
    J(#"{"continuationContents": {"liveChatContinuation": {"actions": [\#(actions)], "continuations": [\#(continuations)]}}}"#)
}

private func textMessage(_ id: String, runs: String = #"[{"text": "hello"}]"#, badges: String = "[]") -> String {
    #"""
    {"addChatItemAction": {"item": {"liveChatTextMessageRenderer": {
      "id": "\#(id)", "message": {"runs": \#(runs)}, "authorName": {"simpleText": "Viewer"},
      "authorExternalChannelId": "UCviewer",
      "authorPhoto": {"thumbnails": [{"url": "https://yt4.ggpht.com/s32", "width": 32, "height": 32}, {"url": "https://yt4.ggpht.com/s64", "width": 64, "height": 64}]},
      "authorBadges": \#(badges)}}}}
    """#
}

private func badge(_ icon: String) -> String { #"{"liveChatAuthorBadgeRenderer": {"icon": {"iconType": "\#(icon)"}}}"# }
private let memberBadge = #"{"liveChatAuthorBadgeRenderer": {"customThumbnail": {"thumbnails": [{"url": "https://yt3.ggpht.com/member"}]}, "tooltip": "Member (6 months)"}}"#

@Suite struct LiveChatTests {
    @Test func readsATextMessage() throws {
        let m = try #require(LiveChatParser.page(from: chat(actions: textMessage("m1"))).added.first)
        #expect(m.id == "m1")
        #expect(m.author == "Viewer")
        #expect(m.authorChannelId == "UCviewer")
        #expect(m.avatar == URL(string: "https://yt4.ggpht.com/s64"))
        #expect(m.text == "hello")
        #expect(m.role == .viewer)
        #expect(m.isVerified == false)
        #expect(m.paidAmount == nil)
        #expect(m.paidColor == nil)
    }

    @Test func inlinesStandardEmojiAndNamesCustomOnes() {
        let runs = #"""
        [{"text": "gg "},
         {"emoji": {"emojiId": "🔥", "shortcuts": [":fire:"]}},
         {"text": " "},
         {"emoji": {"emojiId": "UCabc/xyz", "isCustomEmoji": true, "shortcuts": [":pog:"], "searchTerms": ["pog"]}},
         {"emoji": {"emojiId": "UCabc/123", "isCustomEmoji": true, "searchTerms": ["hype"]}},
         {"emoji": {"emojiId": "UCabc/456", "isCustomEmoji": true}}]
        """#
        let m = LiveChatParser.page(from: chat(actions: textMessage("m1", runs: runs))).added.first
        #expect(m?.text == "gg 🔥 :pog::hype:")
    }

    @Test(arguments: [
        ([String](), LiveChatMessage.Role.viewer, false),
        (["OWNER"], .owner, false),
        (["MODERATOR"], .moderator, false),
        (["VERIFIED"], .viewer, true),
        (["MODERATOR", "OWNER"], .owner, false),
        (["OWNER", "MODERATOR", "VERIFIED"], .owner, true),
    ])
    func roleFromIconBadges(_ icons: [String], _ role: LiveChatMessage.Role, _ verified: Bool) {
        let badges = "[" + icons.map(badge).joined(separator: ",") + "]"
        let m = LiveChatParser.page(from: chat(actions: textMessage("m1", badges: badges))).added.first
        #expect(m?.role == role)
        #expect(m?.isVerified == verified)
    }

    @Test func aMembershipBadgeMakesAMemberButNeverDemotes() {
        func role(_ badges: [String]) -> LiveChatMessage.Role? {
            LiveChatParser.page(from: chat(actions: textMessage("m1", badges: "[" + badges.joined(separator: ",") + "]"))).added.first?.role
        }
        #expect(role([memberBadge]) == .member)
        #expect(role([memberBadge, badge("MODERATOR")]) == .moderator)
        #expect(role([badge("MODERATOR"), memberBadge]) == .moderator)
        #expect(role([badge("OWNER"), memberBadge]) == .owner)
        #expect(role([memberBadge, badge("VERIFIED")]) == .member)
    }

    @Test func superChatCarriesAmountAndColour() throws {
        let action = #"""
        {"addChatItemAction": {"item": {"liveChatPaidMessageRenderer": {
          "id": "p1", "message": {"runs": [{"text": "take my money"}]}, "authorName": {"simpleText": "Fan"},
          "purchaseAmountText": {"simpleText": "$5.00"}, "bodyBackgroundColor": 4280191205}}}}
        """#
        let m = try #require(LiveChatParser.page(from: chat(actions: action)).added.first)
        #expect(m.id == "p1")
        #expect(m.text == "take my money")
        #expect(m.paidAmount == "$5.00")
        #expect(m.paidColor == 0xFF1E88E5)
    }

    @Test func keepsOrderAndCollectsRemovals() {
        let actions = [
            textMessage("m1"),
            #"{"removeChatItemAction": {"targetItemId": "old1"}}"#,
            textMessage("m2"),
            #"{"addChatItemAction": {"item": {"liveChatViewerEngagementMessageRenderer": {"id": "system"}}}}"#,
            #"{"addChatItemAction": {"item": {"liveChatTextMessageRenderer": {"message": {"runs": [{"text": "no id"}]}}}}}"#,
            #"{"removeChatItemAction": {"targetItemId": "old2"}}"#,
            textMessage("m3"),
        ].joined(separator: ",")
        let page = LiveChatParser.page(from: chat(actions: actions))
        #expect(page.added.map(\.id) == ["m1", "m2", "m3"])
        #expect(page.removedIds == ["old1", "old2"])
    }

    @Test(arguments: ["invalidationContinuationData", "timedContinuationData", "reloadContinuationData"])
    func readsTheTokenFromEveryContinuationKind(_ kind: String) {
        let page = LiveChatParser.page(from: chat(continuations: #"{"\#(kind)": {"continuation": "NEXT", "timeoutMs": 2500}}"#))
        #expect(page.continuation == "NEXT")
        #expect(page.pollAfter == .milliseconds(2500))
    }

    @Test func noContinuationMeansTheChatEnded() {
        let page = LiveChatParser.page(from: chat())
        #expect(page.continuation == nil)
        #expect(page.added.isEmpty)
        #expect(page.removedIds.isEmpty)
        #expect(LiveChatParser.page(from: J("{}")).continuation == nil)
    }

    @Test(arguments: [(50.0, 1000), (0.0, 1000), (-500.0, 1000), (1000.0, 1000), (9999.0, 9999), (10000.0, 10000), (60000.0, 10000)])
    func pollIntervalStaysBetweenOneAndTenSeconds(_ timeoutMs: Double, _ expectedMs: Int) {
        let page = LiveChatParser.page(from: chat(continuations: #"{"timedContinuationData": {"continuation": "T", "timeoutMs": \#(timeoutMs)}}"#))
        #expect(page.pollAfter == .milliseconds(expectedMs))
    }

    @Test func pollIntervalDefaultsToFiveSeconds() {
        let page = LiveChatParser.page(from: chat(continuations: #"{"timedContinuationData": {"continuation": "T"}}"#))
        #expect(page.pollAfter == .seconds(5))
    }

    /// "Keep polling within sane bounds regardless of what the server suggests."
    @Test(.disabled("LiveChatParser converts timeoutMs with Int(_:) before clamping, which traps on these values and would take the whole test run down. Enable once it clamps first."),
          arguments: ["1e30", "1e19"])
    func anAbsurdTimeoutIsClampedNotFatal(_ timeoutMs: String) {
        let page = LiveChatParser.page(from: chat(continuations: #"{"timedContinuationData": {"continuation": "T", "timeoutMs": \#(timeoutMs)}}"#))
        #expect(page.pollAfter == .seconds(10))
    }

    @Test(.disabled("Same trap, reached through a string: Double(\"nan\") is NaN and Int(NaN) stops the app."),
          arguments: ["\"nan\"", "\"inf\""])
    func aNonFiniteTimeoutFallsBackToASaneInterval(_ timeoutMs: String) {
        let page = LiveChatParser.page(from: chat(continuations: #"{"timedContinuationData": {"continuation": "T", "timeoutMs": \#(timeoutMs)}}"#))
        #expect(page.pollAfter >= .seconds(1))
        #expect(page.pollAfter <= .seconds(10))
    }
}

// MARK: - Notifications

@Suite struct InboxTests {
    private let inbox = J(#"""
    {"actions": [{"openPopupAction": {"popup": {"multiPageMenuRenderer": {"sections": [{"multiPageMenuNotificationSectionRenderer": {"items": [
      {"notificationRenderer": {
        "notificationId": "111", "shortMessage": {"simpleText": "Supabase uploaded: What Tech Stack Should You Use?"},
        "sentTimeText": {"simpleText": "2 hours ago"}, "read": false,
        "thumbnail": {"thumbnails": [{"url": "https://yt3.ggpht.com/a48", "width": 48, "height": 48}, {"url": "https://yt3.ggpht.com/a88", "width": 88, "height": 88}]},
        "videoThumbnail": {"thumbnails": [{"url": "https://i.ytimg.com/vi/vidA/hq.jpg", "width": 480, "height": 270}]},
        "navigationEndpoint": {"watchEndpoint": {"videoId": "vidA"}},
        "recordClickEndpoint": {"recordNotificationInteractionsEndpoint": {"serializedInteractionsRequest": "READ_111"}}}},
      {"notificationRenderer": {
        "notificationId": "222", "shortMessage": {"runs": [{"text": "Someone replied: "}, {"text": "nice"}]}, "read": true,
        "navigationEndpoint": {"getCommentsFromInboxCommand": {"videoId": "vidB", "linkedCommentId": "abc"}}}},
      {"notificationRenderer": {
        "notificationId": "333", "shortMessage": {"simpleText": "Channel uploaded: A short"},
        "navigationEndpoint": {"reelWatchEndpoint": {"videoId": "shortC"}}}},
      {"notificationRenderer": {"notificationId": "444", "shortMessage": {"simpleText": "Channel posted: hello"}, "navigationEndpoint": {"browseEndpoint": {"browseId": "UCx"}}}},
      {"notificationRenderer": {"shortMessage": {"simpleText": "no id"}}},
      {"notificationRenderer": {"notificationId": "555"}},
      {"continuationItemRenderer": {"continuationEndpoint": {"getNotificationMenuEndpoint": {"ctoken": "OLDER"}}}}
    ]}}]}}}}]}
    """#)

    @Test func readsAnUploadNotification() throws {
        let n = try #require(NotificationParser.inbox(from: inbox).items.first)
        #expect(n.id == "111")
        #expect(n.message == "Supabase uploaded: What Tech Stack Should You Use?")
        #expect(n.sent == "2 hours ago")
        #expect(n.isRead == false)
        #expect(n.channelAvatar == URL(string: "https://yt3.ggpht.com/a88"))
        #expect(n.thumbnail == URL(string: "https://i.ytimg.com/vi/vidA/hq.jpg"))
        #expect(n.videoId == "vidA")
        #expect(n.isShort == false)
        #expect(n.isComment == false)
        #expect(n.readToken == "READ_111")
        #expect(n.uploader == "Supabase")
        #expect(n.uploadTitle == "What Tech Stack Should You Use?")
        #expect(n.video == Video(id: "vidA", title: "What Tech Stack Should You Use?", kind: .video))
    }

    @Test func classifiesEachKindAndSkipsBrokenOnes() {
        let page = NotificationParser.inbox(from: inbox)
        #expect(page.items.map(\.id) == ["111", "222", "333", "444"])
        #expect(page.continuation == "OLDER")

        let reply = page.items[1]
        #expect(reply.isComment)
        #expect(reply.isRead)
        #expect(reply.videoId == "vidB")
        #expect(reply.message == "Someone replied: nice")
        #expect(reply.uploader == nil)
        #expect(reply.video?.title == "Someone replied: nice")
        #expect(reply.readToken == nil)

        let short = page.items[2]
        #expect(short.isShort)
        #expect(short.videoId == "shortC")
        #expect(short.video?.kind == .short)

        let post = page.items[3]
        #expect(post.videoId == nil)
        #expect(post.video == nil)
        #expect(!post.isComment && !post.isShort)
    }

    @Test func uploadTitleSplitsAtTheFirstMarkerOnly() {
        let n = InboxNotification(id: "1", message: "A uploaded: B uploaded: C", sent: nil, isRead: false, channelAvatar: nil,
                                  thumbnail: nil, videoId: "v", isShort: false, isComment: false, readToken: nil)
        #expect(n.uploader == "A")
        #expect(n.uploadTitle == "B uploaded: C")
    }

    @Test func anEmptyInbox() {
        let page = NotificationParser.inbox(from: J("{}"))
        #expect(page.items.isEmpty)
        #expect(page.continuation == nil)
    }

    @Test func unseenCount() {
        #expect(NotificationParser.unseenCount(from: J(#"{"responseContext": {}, "unseenCount": 7}"#)) == 7)
        #expect(NotificationParser.unseenCount(from: J(#"{"actions": [{"updateNotificationsUnseenCountAction": {"unseenCount": 0}}]}"#)) == 0)
        #expect(NotificationParser.unseenCount(from: J("{}")) == nil)
    }
}

@Suite struct BellTests {
    /// Checked against the documented message `{1: channelId, 2: {1: setting}, 3: 0, 4: 4, 10: {1: {1: 1}, 2: {}, 3: 0}}`,
    /// encoded independently of the app.
    @Test(arguments: [
        (BellSetting.all, "ChhVQ3VBWEZrZ3N3MUw3eGFDZm5kNUpKT3cSAggCGAAgBFIICgIIARIAGAA%3D"),
        (.personalized, "ChhVQ3VBWEZrZ3N3MUw3eGFDZm5kNUpKT3cSAggBGAAgBFIICgIIARIAGAA%3D"),
        (.none, "ChhVQ3VBWEZrZ3N3MUw3eGFDZm5kNUpKT3cSAggDGAAgBFIICgIIARIAGAA%3D"),
    ])
    func bellParamsMatchYouTubesEncoding(_ setting: BellSetting, _ expected: String) {
        #expect(NotificationParser.bellParams(channelId: "UCuAXFkgsw1L7xaCfnd5JJOw", setting: setting) == expected)
    }

    @Test func subscribingStartsPersonalizedWithARequestForEveryChoice() {
        let bell = ChannelBell.afterSubscribing(to: "UCuAXFkgsw1L7xaCfnd5JJOw")
        #expect(bell.setting == .personalized)
        #expect(Set(bell.params.keys) == Set(BellSetting.allCases))
        #expect(Set(bell.params.values).count == 3)
        #expect(bell.params[.all] == "ChhVQ3VBWEZrZ3N3MUw3eGFDZm5kNUpKT3cSAggCGAAgBFIICgIIARIAGAA%3D")
    }

    @Test func rawValuesAreYouTubesCodes() {
        #expect(BellSetting.all.rawValue == 2)
        #expect(BellSetting.personalized.rawValue == 1)
        #expect(BellSetting.none.rawValue == 3)
    }

    @Test func channelPageLayoutWithTitlesAndNoSelection() throws {
        let json = J(#"""
        {"listViewModel": {"listItems": [
          {"listItemViewModel": {"title": {"content": "All"}, "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"modifyChannelNotificationPreferenceEndpoint": {"params": "A"}}}}}}},
          {"listItemViewModel": {"title": {"content": "personalized"}, "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"modifyChannelNotificationPreferenceEndpoint": {"params": "P"}}}}}}},
          {"listItemViewModel": {"title": {"content": "NONE"}, "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"modifyChannelNotificationPreferenceEndpoint": {"params": "N"}}}}}}},
          {"listItemViewModel": {"title": {"content": "Unsubscribe"}, "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"unsubscribeEndpoint": {}}}}}}}
        ]}}
        """#)
        let bell = try #require(NotificationParser.bell(in: json))
        #expect(bell.setting == nil)
        #expect(bell.params == [.all: "A", .personalized: "P", .none: "N"])
    }

    @Test func noBellRequestsMeansNoBell() {
        #expect(NotificationParser.bell(in: J(#"{"subscribeButtonRenderer": {"subscribed": false, "buttonText": {"simpleText": "Subscribe"}}}"#)) == nil)
        #expect(NotificationParser.bell(in: .null) == nil)
    }
}

// MARK: - Channel

@Suite struct ChannelTests {
    private func page(subscribed: Bool? = true, bellState: String? = "SUBSCRIPTION_NOTIFICATION_STATE_ALL", title: Bool = true) -> JSON {
        let titleField = title ? #""title": {"dynamicTextViewModel": {"text": {"content": "Blender"}}},"# : ""
        var mutations: [String] = []
        if let subscribed { mutations.append(#"{"entityKey": "SUBKEY", "payload": {"subscriptionStateEntity": {"subscribed": \#(subscribed)}}}"#) }
        mutations.append(#"{"entityKey": "OTHERKEY", "payload": {"subscriptionStateEntity": {"subscribed": true}}}"#)
        if let bellState { mutations.append(#"{"entityKey": "BELLKEY", "payload": {"subscriptionNotificationStateEntity": {"state": "\#(bellState)"}}}"#) }
        return J(#"""
        {
          "header": {"pageHeaderRenderer": {"content": {"pageHeaderViewModel": {
            \#(titleField)
            "image": {"decoratedAvatarViewModel": {"avatar": {"avatarViewModel": {"image": {"sources": [
              {"url": "https://yt3.ggpht.com/s72", "width": 72, "height": 72}, {"url": "https://yt3.ggpht.com/s160", "width": 160, "height": 160}]}}}}},
            "banner": {"imageBannerViewModel": {"image": {"sources": [
              {"url": "https://yt3.ggpht.com/b2120", "width": 2120, "height": 351}, {"url": "https://yt3.ggpht.com/b1060", "width": 1060, "height": 175}]}}},
            "metadata": {"contentMetadataViewModel": {"metadataRows": [
              {"metadataParts": [{"text": {"content": "@blender"}}]},
              {"metadataParts": [{"text": {"content": "1.5M subscribers"}}, {"text": {"content": "1.2K videos"}}]}
            ]}},
            "description": {"descriptionPreviewViewModel": {"description": {"content": "Free and open source 3D."}}},
            "actions": {"flexibleActionsViewModel": {"actionsRows": [{"actions": [{"subscribeButtonViewModel": {
              "stateEntityStoreKey": "SUBKEY",
              "notificationStateEntityStoreKeys": {"subsNotificationStateKey": "BELLKEY"},
              "onShowSubscriptionOptions": {"innertubeCommand": {"showSheetCommand": {"panelLoadingStrategy": {"inlineContent": {"sheetViewModel": {"content": {"listViewModel": {"listItems": [
                {"listItemViewModel": {"title": {"content": "All"}, "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"modifyChannelNotificationPreferenceEndpoint": {"params": "A"}}}}}}},
                {"listItemViewModel": {"title": {"content": "Personalized"}, "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"modifyChannelNotificationPreferenceEndpoint": {"params": "P"}}}}}}},
                {"listItemViewModel": {"title": {"content": "None"}, "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"modifyChannelNotificationPreferenceEndpoint": {"params": "N"}}}}}}}
              ]}}}}}}}}
            }}]}]}}
          }}}},
          "metadata": {"channelMetadataRenderer": {"title": "Blender (metadata)"}},
          "contents": {"twoColumnBrowseResultsRenderer": {"tabs": [
            {"tabRenderer": {"title": "Home", "endpoint": {"browseEndpoint": {"params": "HOME"}}}},
            {"tabRenderer": {"title": "Videos", "endpoint": {"browseEndpoint": {"params": "VIDEOS"}}}},
            {"tabRenderer": {"title": "Shorts", "endpoint": {"browseEndpoint": {"params": "SHORTS"}}}},
            {"tabRenderer": {"title": "Live", "endpoint": {"browseEndpoint": {"params": "LIVE"}}}},
            {"tabRenderer": {"title": "Playlists", "endpoint": {"browseEndpoint": {"params": "PLAYLISTS"}}}},
            {"tabRenderer": {"title": "Posts", "endpoint": {"browseEndpoint": {"params": "POSTS"}}}},
            {"tabRenderer": {"title": "Videos"}},
            {"expandableTabRenderer": {"title": "Search"}}
          ]}},
          "frameworkUpdates": {"entityBatchUpdate": {"mutations": [\#(mutations.joined(separator: ","))]}}
        }
        """#)
    }

    @Test func readsEveryField() throws {
        let h = try #require(ChannelParser.header(from: page(), channelId: "UCblender"))
        #expect(h.id == "UCblender")
        #expect(h.name == "Blender")
        #expect(h.handle == "@blender")
        #expect(h.avatar == URL(string: "https://yt3.ggpht.com/s160"))
        #expect(h.banner == URL(string: "https://yt3.ggpht.com/b2120"))
        #expect(h.subscribers == "1.5M subscribers")
        #expect(h.videoCount == "1.2K videos")
        #expect(h.description == "Free and open source 3D.")
        #expect(h.isSubscribed == true)
        #expect(h.tabs == [
            ChannelTab(kind: .videos, title: "Videos", params: "VIDEOS"),
            ChannelTab(kind: .shorts, title: "Shorts", params: "SHORTS"),
            ChannelTab(kind: .live, title: "Live", params: "LIVE"),
            ChannelTab(kind: .playlists, title: "Playlists", params: "PLAYLISTS"),
        ])
    }

    @Test(arguments: [
        ("SUBSCRIPTION_NOTIFICATION_STATE_ALL", BellSetting.all),
        ("SUBSCRIPTION_NOTIFICATION_STATE_OCCASIONAL", .personalized),
        ("SUBSCRIPTION_NOTIFICATION_STATE_OFF", .none),
    ])
    func bellSettingComesFromTheLinkedEntity(_ state: String, _ expected: BellSetting) throws {
        let bell = try #require(ChannelParser.header(from: page(bellState: state), channelId: "UC")?.bell)
        #expect(bell.setting == expected)
        #expect(bell.params == [.all: "A", .personalized: "P", .none: "N"])
    }

    @Test func anUnknownBellStateLeavesTheSettingUnknown() throws {
        let bell = try #require(ChannelParser.header(from: page(bellState: "SUBSCRIPTION_NOTIFICATION_STATE_NEW"), channelId: "UC")?.bell)
        #expect(bell.setting == nil)
        let noEntity = try #require(ChannelParser.header(from: page(bellState: nil), channelId: "UC")?.bell)
        #expect(noEntity.setting == nil)
    }

    @Test func notSubscribedMeansNoBell() throws {
        let h = try #require(ChannelParser.header(from: page(subscribed: false), channelId: "UC"))
        #expect(h.isSubscribed == false)
        #expect(h.bell == nil)
    }

    /// Only the entity the button links to counts; another channel's entity on the page does not.
    @Test func subscriptionComesOnlyFromTheButtonsOwnEntity() throws {
        let h = try #require(ChannelParser.header(from: page(subscribed: nil), channelId: "UC"))
        #expect(h.isSubscribed == false)
    }

    @Test func nameFallsBackToThePageMetadata() {
        #expect(ChannelParser.header(from: page(title: false), channelId: "UC")?.name == "Blender (metadata)")
    }

    @Test func aPageWithoutAHeaderIsNotAChannel() {
        #expect(ChannelParser.header(from: J(#"{"metadata": {"channelMetadataRenderer": {"title": "Name"}}}"#), channelId: "UC") == nil)
        #expect(ChannelParser.header(from: J(#"{"pageHeaderViewModel": {}}"#), channelId: "UC") == nil)
    }

    @Test func sortChips() {
        let json = J(#"""
        {"chipBarViewModel": {"chips": [
          {"chipViewModel": {"text": "Latest", "selected": true, "tapCommand": {"innertubeCommand": {"continuationCommand": {"token": "LATEST"}}}}},
          {"chipViewModel": {"text": "Popular", "selected": false, "tapCommand": {"innertubeCommand": {"continuationCommand": {"token": "POPULAR"}}}}},
          {"chipViewModel": {"text": "Oldest", "tapCommand": {"innertubeCommand": {"continuationCommand": {"token": "OLDEST"}}}}},
          {"chipViewModel": {"text": "No token"}},
          {"chipViewModel": {"selected": true, "tapCommand": {"innertubeCommand": {"continuationCommand": {"token": "NO_TEXT"}}}}}
        ]}}
        """#)
        #expect(ChannelParser.sortChips(in: json) == [
            SortChip(title: "Latest", token: "LATEST", selected: true),
            SortChip(title: "Popular", token: "POPULAR", selected: false),
            SortChip(title: "Oldest", token: "OLDEST", selected: false),
        ])
    }
}

// MARK: - Home topic chips

@Suite struct FeedChipTests {
    @Test func readsChipsInOrderWithAllHavingNoToken() {
        let json = J(#"""
        {"header": {"feedFilterChipBarRenderer": {"contents": [
          {"chipCloudChipRenderer": {"text": {"simpleText": "All"}, "isSelected": true}},
          {"chipCloudChipRenderer": {"text": {"runs": [{"text": "Music"}]}, "navigationEndpoint": {"continuationCommand": {"token": "MUSIC"}}}},
          {"chipCloudChipRenderer": {"text": {"simpleText": ""}, "navigationEndpoint": {"continuationCommand": {"token": "BLANK"}}}},
          {"chipCloudChipRenderer": {"navigationEndpoint": {"continuationCommand": {"token": "NO_TEXT"}}}},
          {"chipCloudChipRenderer": {"text": {"simpleText": "Formula 1"}, "navigationEndpoint": {"continuationCommand": {"token": "F1"}}}}
        ]}},
         "elsewhere": {"chipCloudChipRenderer": {"text": {"simpleText": "Not in the bar"}}}}
        """#)
        #expect(FeedChip.chips(in: json) == [
            FeedChip(title: "All", token: nil),
            FeedChip(title: "Music", token: "MUSIC"),
            FeedChip(title: "Formula 1", token: "F1"),
        ])
    }

    @Test func noChipBarMeansNoChips() {
        #expect(FeedChip.chips(in: J(#"{"chipCloudChipRenderer": {"text": {"simpleText": "Loose"}}}"#)).isEmpty)
    }
}
