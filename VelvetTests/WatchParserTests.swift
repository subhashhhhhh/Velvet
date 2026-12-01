import Foundation
import Testing
@testable import Velvet

// MARK: - Watch page

private func watchPage(
    likeDefault: String = "68K", likeToggled: String = "68K", likeStatus: String? = "INDIFFERENT",
    secondary: String? = nil, extra: String = ""
) -> JSON {
    let status = likeStatus.map { #""likeStatusEntity": {"likeStatus": "\#($0)"},"# } ?? ""
    let secondaryInfo = secondary ?? #"""
    {"owner": {"videoOwnerRenderer": {
        "title": {"runs": [{"text": "Blender Studio"}]},
        "navigationEndpoint": {"browseEndpoint": {"browseId": "UCowner", "canonicalBaseUrl": "/@BlenderStudio"}},
        "subscriberCountText": {"simpleText": "1.5M subscribers"},
        "thumbnail": {"thumbnails": [
          {"url": "https://yt3.ggpht.com/s48", "width": 48, "height": 48},
          {"url": "https://yt3.ggpht.com/s176", "width": 176, "height": 176},
          {"url": "https://yt3.ggpht.com/s88", "width": 88, "height": 88}
        ]}
     }},
     "subscribeButton": {"subscribeButtonRenderer": {"subscribed": false}},
     "attributedDescription": {"content": "Plain description"}}
    """#
    return J(#"""
    {
      "contents": {"twoColumnWatchNextResults": {
        "results": {"results": {"contents": [
          {"videoPrimaryInfoRenderer": {
            "title": {"runs": [{"text": "Watch "}, {"text": "title"}]},
            "viewCount": {"videoViewCountRenderer": {"viewCount": {"simpleText": "1,234,567 views"}, "shortViewCount": {"simpleText": "1.2M views"}}},
            "relativeDateText": {"simpleText": "2 years ago"},
            "dateText": {"simpleText": "Mar 3, 2024"},
            "videoActions": {"menuRenderer": {"topLevelButtons": [{"segmentedLikeDislikeButtonViewModel": {
              "likeButtonViewModel": {"likeButtonViewModel": {
                \#(status)
                "toggleButtonViewModel": {"toggleButtonViewModel": {
                  "defaultButtonViewModel": {"buttonViewModel": {"title": "\#(likeDefault)"}},
                  "toggledButtonViewModel": {"buttonViewModel": {"title": "\#(likeToggled)"}}
                }}
              }}
            }}]}}
          }},
          {"videoSecondaryInfoRenderer": \#(secondaryInfo)},
          {"itemSectionRenderer": {"sectionIdentifier": "something-else", "contents": [{"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "WRONG_SECTION"}}}}]}},
          {"itemSectionRenderer": {"sectionIdentifier": "comment-item-section", "contents": [{"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "COMMENTS"}}}}]}}
        ]}},
        "secondaryResults": {"secondaryResults": {"results": [
          {"lockupViewModel": {"contentId": "related0001", "metadata": {"lockupMetadataViewModel": {"title": {"content": "Related 1"}}}}},
          {"lockupViewModel": {"contentId": "current0001", "metadata": {"lockupMetadataViewModel": {"title": {"content": "This video again"}}}}},
          {"compactVideoRenderer": {"videoId": "related0002", "title": {"simpleText": "Related 2"}}},
          {"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "RELATED_1"}}}},
          {"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "RELATED_LAST"}}}}
        ]}}
        \#(extra)
      }}
    }
    """#)
}

private func described(_ attributed: String) -> String? {
    WatchParser.details(from: watchPage(secondary: #"{"attributedDescription": \#(attributed)}"#), videoId: "current0001")?.description
}

@Suite struct WatchDetailsTests {
    @Test func readsEveryField() throws {
        let d = try #require(WatchParser.details(from: watchPage(), videoId: "current0001"))
        #expect(d.videoId == "current0001")
        #expect(d.title == "Watch title")
        #expect(d.viewCount == "1,234,567 views")
        #expect(d.shortViewCount == "1.2M views")
        #expect(d.publishedRelative == "2 years ago")
        #expect(d.publishedDate == "Mar 3, 2024")
        #expect(d.description == "Plain description")
        #expect(d.channel == ChannelInfo(id: "UCowner", name: "Blender Studio", avatar: URL(string: "https://yt3.ggpht.com/s176"),
                                         subscribers: "1.5M subscribers", handlePath: "/@BlenderStudio"))
        #expect(d.isSubscribed == false)
        #expect(d.bell == nil)
        #expect(d.likeCount == "68K")
        #expect(d.likeCountWhenLiked == "68K")
        #expect(d.likeStatus == .none)
        #expect(d.relatedContinuation == "RELATED_LAST")
        #expect(d.commentsToken == "COMMENTS")
        #expect(d.liveChatToken == nil)
    }

    @Test func aPageWithoutPrimaryInfoIsNotAWatchPage() {
        #expect(WatchParser.details(from: J("{}"), videoId: "x") == nil)
        #expect(WatchParser.details(from: J(#"{"contents":{"twoColumnWatchNextResults":{"results":{"results":{"contents":[{"videoPrimaryInfoRenderer":{}}]}}}}}"#), videoId: "x") == nil)
    }

    @Test func relatedKeepsOrderAndLeavesOutTheVideoItself() throws {
        let d = try #require(WatchParser.details(from: watchPage(), videoId: "current0001"))
        #expect(d.related.map(\.id) == ["related0001", "related0002"])
    }

    @Test(arguments: [("LIKE", LikeStatus.like), ("DISLIKE", .dislike), ("INDIFFERENT", .none), ("SOMETHING_NEW", .none)])
    func likeStatus(_ raw: String, _ expected: LikeStatus) {
        #expect(WatchParser.details(from: watchPage(likeStatus: raw), videoId: "x")?.likeStatus == expected)
    }

    @Test func aMissingLikeStatusMeansNotLiked() {
        #expect(WatchParser.details(from: watchPage(likeStatus: nil), videoId: "x")?.likeStatus == LikeStatus.none)
    }

    /// With no likes (or hidden counts) the button says "Like"; that is not a count.
    @Test func aLikeButtonWithoutANumberHasNoCount() {
        let d = WatchParser.details(from: watchPage(likeDefault: "Like", likeToggled: "1"), videoId: "x")
        #expect(d?.likeCount == nil)
        #expect(d?.likeCountWhenLiked == "1")
    }

    @Test func subscribedFromTheButton() {
        let page = watchPage(secondary: #"{"subscribeButton": {"subscribeButtonRenderer": {"subscribed": true}}}"#)
        #expect(WatchParser.details(from: page, videoId: "x")?.isSubscribed == true)
    }

    @Test func subscribedFromTheEntityWhenTheButtonDoesNotSay() {
        guard case .object(var o) = watchPage(secondary: #"{"description": {"runs": [{"text": "old style"}]}}"#) else { return }
        o["frameworkUpdates"] = J(#"{"entityBatchUpdate": {"mutations": [{"payload": {"subscriptionStateEntity": {"subscribed": true}}}]}}"#)
        let d = WatchParser.details(from: .object(o), videoId: "x")
        #expect(d?.isSubscribed == true)
        #expect(d?.description == "old style")
    }

    /// The button's own flag is the answer when it has one, even when it says no.
    @Test func theButtonOutranksTheEntity() {
        guard case .object(var o) = watchPage() else { return }
        o["frameworkUpdates"] = J(#"{"entityBatchUpdate": {"mutations": [{"payload": {"subscriptionStateEntity": {"subscribed": true}}}]}}"#)
        #expect(WatchParser.details(from: .object(o), videoId: "x")?.isSubscribed == false)
    }

    @Test func bellIsReadOnlyForSubscribedChannels() throws {
        let menu = #"""
        "notificationPreferenceButton": {"subscriptionNotificationToggleButtonRenderer": {"command": {"commandExecutorCommand": {"commands": [{"openPopupAction": {"popup": {"menuPopupRenderer": {"items": [
          {"menuServiceItemRenderer": {"text": {"simpleText": "All"}, "isSelected": true, "serviceEndpoint": {"modifyChannelNotificationPreferenceEndpoint": {"params": "P_ALL"}}}},
          {"menuServiceItemRenderer": {"text": {"simpleText": "Personalized"}, "isSelected": false, "serviceEndpoint": {"modifyChannelNotificationPreferenceEndpoint": {"params": "P_PERS"}}}},
          {"menuServiceItemRenderer": {"text": {"simpleText": "None"}, "serviceEndpoint": {"modifyChannelNotificationPreferenceEndpoint": {"params": "P_NONE"}}}},
          {"menuServiceItemRenderer": {"text": {"simpleText": "Unsubscribe"}, "serviceEndpoint": {"signalServiceEndpoint": {}}}}
        ]}}}}]}}}}
        """#
        let subscribed = watchPage(secondary: #"{"subscribeButton": {"subscribeButtonRenderer": {"subscribed": true, \#(menu)}}}"#)
        let bell = try #require(WatchParser.details(from: subscribed, videoId: "x")?.bell)
        #expect(bell.setting == .all)
        #expect(bell.params == [.all: "P_ALL", .personalized: "P_PERS", .none: "P_NONE"])

        let notSubscribed = watchPage(secondary: #"{"subscribeButton": {"subscribeButtonRenderer": {"subscribed": false, \#(menu)}}}"#)
        #expect(WatchParser.details(from: notSubscribed, videoId: "x")?.bell == nil)
    }

    @Test func noCommentsSectionMeansNoToken() {
        guard case .object(var o) = watchPage() else { return }
        o["contents"] = J(#"{"twoColumnWatchNextResults": {"results": {"results": {"contents": [{"videoPrimaryInfoRenderer": {"title": {"simpleText": "T"}}}]}}}}"#)
        let d = WatchParser.details(from: .object(o), videoId: "x")
        #expect(d?.commentsToken == nil)
        #expect(d?.relatedContinuation == nil)
        #expect(d?.related.isEmpty == true)
        #expect(d?.channel == nil)
        #expect(d?.description == "")
    }

    @Test func liveChatToken() {
        let live = watchPage(extra: #", "conversationBar": {"liveChatRenderer": {"continuations": [{"reloadContinuationData": {"continuation": "CHAT"}}]}}"#)
        #expect(WatchParser.details(from: live, videoId: "x")?.liveChatToken == "CHAT")
        let replay = watchPage(extra: #", "conversationBar": {"liveChatRenderer": {"isReplay": true, "continuations": [{"reloadContinuationData": {"continuation": "CHAT"}}]}}"#)
        #expect(WatchParser.details(from: replay, videoId: "x")?.liveChatToken == nil)
    }
}

// MARK: - Description links

@Suite struct DescriptionTests {
    @Test func aShortenedLinkIsWrittenOutInFull() {
        let text = described(#"""
        {"content": "Get it: https://studio.blender.org/projects/b... now",
         "commandRuns": [{"startIndex": 8, "length": 40, "onTap": {"innertubeCommand": {"urlEndpoint": {"url": "https://studio.blender.org/projects/big-buck-bunny/"}}}}]}
        """#)
        #expect(text == "Get it: https://studio.blender.org/projects/big-buck-bunny/ now")
    }

    @Test func aRedirectIsUnwrappedToItsDestination() {
        let text = described(#"""
        {"content": "Chat: / discord",
         "commandRuns": [{"startIndex": 6, "length": 9, "onTap": {"innertubeCommand": {"urlEndpoint": {"url": "https://www.youtube.com/redirect?event=video_description&redir_token=abc&q=https%3A%2F%2Fdiscord.gg%2Fblender%3Fa%3D1%26b%3D2&v=xyz"}}}}]}
        """#)
        #expect(text == "Chat: https://discord.gg/blender?a=1&b=2")
    }

    @Test func severalLinksAreAllReplacedWhateverOrderTheyComeIn() {
        let text = described(#"""
        {"content": "A a... B b... C c...",
         "commandRuns": [
           {"startIndex": 9, "length": 4, "onTap": {"innertubeCommand": {"urlEndpoint": {"url": "https://b.example/long"}}}},
           {"startIndex": 16, "length": 4, "onTap": {"innertubeCommand": {"urlEndpoint": {"url": "https://c.example/longer/path"}}}},
           {"startIndex": 2, "length": 4, "onTap": {"innertubeCommand": {"urlEndpoint": {"url": "https://a.example/"}}}}
         ]}
        """#)
        #expect(text == "A https://a.example/ B https://b.example/long C https://c.example/longer/path")
    }

    /// Offsets are UTF-16 code units, as YouTube counts them: an emoji before the link is two.
    @Test func offsetsCountUTF16Units() {
        let text = described(#"""
        {"content": "😀é link...",
         "commandRuns": [{"startIndex": 4, "length": 7, "onTap": {"innertubeCommand": {"urlEndpoint": {"url": "https://example.com/full"}}}}]}
        """#)
        #expect(text == "😀é https://example.com/full")
    }

    @Test func runsThatAreNotOutsideLinksLeaveTheTextAlone() {
        let text = described(#"""
        {"content": "At 1:23 see #blender",
         "commandRuns": [
           {"startIndex": 3, "length": 4, "onTap": {"innertubeCommand": {"watchEndpoint": {"videoId": "abc", "startTimeSeconds": 83}}}},
           {"startIndex": 12, "length": 8, "onTap": {"innertubeCommand": {"browseEndpoint": {"browseId": "FEhashtag"}}}}
         ]}
        """#)
        #expect(text == "At 1:23 see #blender")
    }

    @Test(arguments: [
        #"{"startIndex": 5, "length": 100}"#,   // runs past the end
        #"{"startIndex": -1, "length": 3}"#,
        #"{"startIndex": 0, "length": 0}"#,
        #"{"startIndex": 99, "length": 1}"#,
        #"{"length": 4}"#,
        #"{"startIndex": 0}"#,
    ])
    func aRunThatDoesNotFitTheTextIsIgnored(_ range: String) {
        var run = range
        run.removeLast()
        let text = described(#"""
        {"content": "short text", "commandRuns": [\#(run), "onTap": {"innertubeCommand": {"urlEndpoint": {"url": "https://example.com/"}}}}]}
        """#)
        #expect(text == "short text")
    }

    @Test func aLinkAlreadyShownInFullIsLeftAsIs() {
        let text = described(#"""
        {"content": "https://example.com/a",
         "commandRuns": [{"startIndex": 0, "length": 21, "onTap": {"innertubeCommand": {"urlEndpoint": {"url": "https://example.com/a"}}}}]}
        """#)
        #expect(text == "https://example.com/a")
    }

    @Test func aRedirectWithoutADestinationKeepsTheLinkItself() {
        let text = described(#"""
        {"content": "x link",
         "commandRuns": [{"startIndex": 2, "length": 4, "onTap": {"innertubeCommand": {"urlEndpoint": {"url": "https://www.youtube.com/redirect?event=video_description"}}}}]}
        """#)
        #expect(text == "x https://www.youtube.com/redirect?event=video_description")
    }

    @Test func descriptionWithoutRunsIsUnchanged() {
        #expect(described(#"{"content": "Line one\nLine two"}"#) == "Line one\nLine two")
        #expect(described(#"{"content": ""}"#) == "")
    }
}

// MARK: - Comments

private func commentMutations(_ key: String, id: String, text: String = "Nice video", isCreator: Bool = false,
                              toolbar: String = #""likeCountNotliked": "12", "likeCountLiked": "13", "replyCount": "3""#) -> String {
    #"""
    {"entityKey": "\#(key)", "payload": {"commentEntityPayload": {
      "properties": {"commentId": "\#(id)", "content": {"content": "\#(text)"}, "publishedTime": "2 days ago"},
      "author": {"displayName": "@viewer", "channelId": "UCviewer", "avatarThumbnailUrl": "https://yt3.ggpht.com/viewer", "isCreator": \#(isCreator), "isVerified": true},
      "toolbar": {\#(toolbar)}
    }}}
    """#
}

private func commentsResponse(items: String, mutations: String, header: String = "") -> JSON {
    J(#"""
    {"onResponseReceivedEndpoints": [
      \#(header)
      {"reloadContinuationItemsCommand": {"continuationItems": [\#(items)]}}
    ],
    "frameworkUpdates": {"entityBatchUpdate": {"mutations": [\#(mutations)]}}}
    """#)
}

private func thread(_ key: String, replies: String = "", surface: String = "", toolbarKeys: String = "") -> String {
    #"{"commentThreadRenderer": {"commentViewModel": {"commentViewModel": {"commentKey": "\#(key)"\#(surface)\#(toolbarKeys)}}\#(replies)}}"#
}

@Suite struct CommentsTests {
    @Test func readsATopLevelComment() throws {
        let json = commentsResponse(
            items: thread("K1", replies: #", "replies": {"commentRepliesRenderer": {"contents": [{"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "REPLIES_K1"}}}}]}}"#),
            mutations: commentMutations("K1", id: "c1"))
        let page = WatchParser.comments(from: json)
        let c = try #require(page.comments.first)
        #expect(page.comments.count == 1)
        #expect(c.id == "c1")
        #expect(c.author == "@viewer")
        #expect(c.authorChannelId == "UCviewer")
        #expect(c.avatar == URL(string: "https://yt3.ggpht.com/viewer"))
        #expect(c.text == "Nice video")
        #expect(c.published == "2 days ago")
        #expect(c.likeCount == "12")
        #expect(c.likeCountLiked == "13")
        #expect(c.replyCount == 3)
        #expect(c.isCreator == false)
        #expect(c.isVerified == true)
        #expect(c.repliesToken == "REPLIES_K1")
        #expect(c.gif == nil)
        #expect(c.isLiked == false)
        #expect(c.actions == CommentActions())
        #expect(page.continuation == nil)
        #expect(page.createParams == nil)
    }

    @Test func keepsOrderAndReadsTheTrailingContinuation() {
        let json = commentsResponse(
            items: [thread("K2"), thread("K1"), thread("K3"),
                    #"{"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "NEXT_PAGE"}}}}"#].joined(separator: ","),
            mutations: [commentMutations("K1", id: "c1"), commentMutations("K2", id: "c2"), commentMutations("K3", id: "c3")].joined(separator: ","))
        let page = WatchParser.comments(from: json)
        #expect(page.comments.map(\.id) == ["c2", "c1", "c3"])
        #expect(page.continuation == "NEXT_PAGE")
    }

    /// A thread's own "show replies" token is not the page's "load more".
    @Test func aReplyTokenOnTheLastThreadIsNotThePageContinuation() {
        let json = commentsResponse(
            items: thread("K1", replies: #", "replies": {"commentRepliesRenderer": {"contents": [{"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "REPLIES"}}}}]}}"#),
            mutations: commentMutations("K1", id: "c1"))
        #expect(WatchParser.comments(from: json).continuation == nil)
    }

    @Test func replyPagesListViewModelsDirectlyAndAppend() {
        let json = J(#"""
        {"onResponseReceivedEndpoints": [{"appendContinuationItemsAction": {"continuationItems": [
          {"commentViewModel": {"commentKey": "R1"}},
          {"commentViewModel": {"commentKey": "R2"}},
          {"continuationItemRenderer": {"button": {"buttonRenderer": {"command": {"continuationCommand": {"token": "MORE_REPLIES"}}}}}}
        ]}}],
        "frameworkUpdates": {"entityBatchUpdate": {"mutations": [\#(commentMutations("R1", id: "r1")), \#(commentMutations("R2", id: "r2"))]}}}
        """#)
        let page = WatchParser.comments(from: json)
        #expect(page.comments.map(\.id) == ["r1", "r2"])
        #expect(page.comments.allSatisfy { $0.repliesToken == nil })
        #expect(page.continuation == "MORE_REPLIES")
    }

    @Test func theHeaderIsNotACommentAndCarriesTheComposer() {
        let header = #"""
        {"reloadContinuationItemsCommand": {"continuationItems": [{"commentsHeaderRenderer": {"createRenderer": {"commentSimpleboxRenderer": {"submitButton": {"buttonRenderer": {"serviceEndpoint": {"createCommentEndpoint": {"createCommentParams": "CREATE"}}}}}}}}]}},
        """#
        let page = WatchParser.comments(from: commentsResponse(items: thread("K1"), mutations: commentMutations("K1", id: "c1"), header: header))
        #expect(page.comments.map(\.id) == ["c1"])
        #expect(page.createParams == "CREATE")
    }

    @Test func aViewModelWithoutItsEntityIsDropped() {
        let json = commentsResponse(items: [thread("MISSING"), thread("K1"), #"{"somethingElse": {}}"#].joined(separator: ","),
                                    mutations: commentMutations("K1", id: "c1"))
        #expect(WatchParser.comments(from: json).comments.map(\.id) == ["c1"])
    }

    @Test func anEmptyResponseIsAnEmptyPage() {
        let page = WatchParser.comments(from: J("{}"))
        #expect(page.comments.isEmpty)
        #expect(page.continuation == nil)
        #expect(page.createParams == nil)
    }

    @Test func blankLikeCountsAreNil() throws {
        let json = commentsResponse(items: thread("K1"),
                                    mutations: commentMutations("K1", id: "c1", toolbar: #""likeCountNotliked": " ", "likeCountLiked": "", "replyCount": """#))
        let c = try #require(WatchParser.comments(from: json).comments.first)
        #expect(c.likeCount == nil)
        #expect(c.likeCountLiked == nil)
        #expect(c.replyCount == 0)
    }

    @Test func replyCountAsANumber() throws {
        let json = commentsResponse(items: thread("K1"), mutations: commentMutations("K1", id: "c1", toolbar: #""replyCount": 41"#))
        #expect(try #require(WatchParser.comments(from: json).comments.first).replyCount == 41)
    }

    @Test func creatorFlag() throws {
        let json = commentsResponse(items: thread("K1"), mutations: commentMutations("K1", id: "c1", isCreator: true))
        #expect(try #require(WatchParser.comments(from: json).comments.first).isCreator == true)
    }

    @Test func likedStateAndCommandsComeFromTheToolbarEntities() throws {
        let mutations = [
            commentMutations("K1", id: "c1"),
            #"{"entityKey": "STATE1", "payload": {"engagementToolbarStateEntityPayload": {"likeState": "TOOLBAR_LIKE_STATE_LIKED"}}}"#,
            #"""
            {"entityKey": "SURFACE1", "payload": {"engagementToolbarSurfaceEntityPayload": {
              "replyCommand": {"innertubeCommand": {"createCommentReplyDialogEndpoint": {"dialog": {"commentReplyDialogRenderer": {"replyButton": {"buttonRenderer": {"serviceEndpoint": {"createCommentReplyEndpoint": {"createReplyParams": "REPLY"}}}}}}}}},
              "likeCommand": {"innertubeCommand": {"performCommentActionEndpoint": {"action": "LIKE_ACTION"}}},
              "unlikeCommand": {"innertubeCommand": {"performCommentActionEndpoint": {"action": "UNLIKE_ACTION"}}},
              "menuCommand": {"innertubeCommand": {"menuEndpoint": {"menu": {"menuRenderer": {"items": [
                {"menuNavigationItemRenderer": {"text": {"runs": [{"text": "Edit"}]}, "navigationEndpoint": {"updateCommentDialogEndpoint": {"dialog": {"commentDialogRenderer": {"submitButton": {"buttonRenderer": {"serviceEndpoint": {"updateCommentEndpoint": {"updateCommentParams": "EDIT"}}}}}}}}}},
                {"menuNavigationItemRenderer": {"text": {"runs": [{"text": "Delete"}]}, "navigationEndpoint": {"confirmDialogEndpoint": {"content": {"confirmDialogRenderer": {"confirmButton": {"buttonRenderer": {"serviceEndpoint": {"performCommentActionEndpoint": {"action": "DELETE_ACTION"}}}}}}}}}},
                {"menuServiceItemRenderer": {"text": {"runs": [{"text": "Report"}]}, "serviceEndpoint": {"performCommentActionEndpoint": {"action": "REPORT_ACTION"}}}}
              ]}}}}}
            }}}
            """#,
        ].joined(separator: ",")
        let json = commentsResponse(items: thread("K1", toolbarKeys: #", "toolbarStateKey": "STATE1", "toolbarSurfaceKey": "SURFACE1""#), mutations: mutations)
        let c = try #require(WatchParser.comments(from: json).comments.first)
        #expect(c.isLiked == true)
        #expect(c.actions.reply == "REPLY")
        #expect(c.actions.like == "LIKE_ACTION")
        #expect(c.actions.unlike == "UNLIKE_ACTION")
        #expect(c.actions.edit == "EDIT")
        #expect(c.actions.editIsReply == false)
        #expect(c.actions.delete == "DELETE_ACTION")
    }

    @Test func editingAReplyUsesTheReplyEndpoint() throws {
        let mutations = [
            commentMutations("K1", id: "c1"),
            #"{"entityKey": "SURFACE1", "payload": {"engagementToolbarSurfaceEntityPayload": {"menuCommand": {"x": {"updateReplyParams": "EDIT_REPLY"}}}}}"#,
        ].joined(separator: ",")
        let json = commentsResponse(items: thread("K1", toolbarKeys: #", "toolbarSurfaceKey": "SURFACE1""#), mutations: mutations)
        let actions = try #require(WatchParser.comments(from: json).comments.first).actions
        #expect(actions.edit == "EDIT_REPLY")
        #expect(actions.editIsReply == true)
        #expect(actions.delete == nil)
    }

    @Test func deleteIsRecognisedByItsIconInAnyLanguage() throws {
        let mutations = [
            commentMutations("K1", id: "c1"),
            #"""
            {"entityKey": "SURFACE1", "payload": {"engagementToolbarSurfaceEntityPayload": {"menuCommand": {"items": [
              {"menuServiceItemRenderer": {"text": {"simpleText": "Melden"}, "icon": {"iconType": "FLAG"}, "serviceEndpoint": {"performCommentActionEndpoint": {"action": "REPORT"}}}},
              {"menuServiceItemRenderer": {"text": {"simpleText": "Löschen"}, "icon": {"iconType": "DELETE"}, "serviceEndpoint": {"performCommentActionEndpoint": {"action": "DELETE"}}}}
            ]}}}}
            """#,
        ].joined(separator: ",")
        let json = commentsResponse(items: thread("K1", toolbarKeys: #", "toolbarSurfaceKey": "SURFACE1""#), mutations: mutations)
        #expect(try #require(WatchParser.comments(from: json).comments.first).actions.delete == "DELETE")
    }

    @Test func gifAttachment() throws {
        let mutations = [
            commentMutations("K1", id: "c1", text: ""),
            #"""
            {"entityKey": "SURF", "payload": {"commentSurfaceEntityPayload": {"imageAttachmentViewModel": {"commentImageAttachmentViewModel": {
              "width": 480, "height": 270, "image": {"sources": [{"url": "//media.tenor.com/a.webp", "width": 100, "height": 50}]}}}}}}
            """#,
        ].joined(separator: ",")
        let json = commentsResponse(items: thread("K1", surface: #", "commentSurfaceKey": "SURF""#), mutations: mutations)
        let c = try #require(WatchParser.comments(from: json).comments.first)
        #expect(c.text == "")
        #expect(c.gif == CommentGIF(url: URL(string: "https://media.tenor.com/a.webp")!, width: 480, height: 270))
    }

    @Test func gifSizeFallsBackToTheImageSource() throws {
        let mutations = [
            commentMutations("K1", id: "c1"),
            #"{"entityKey": "SURF", "payload": {"commentSurfaceEntityPayload": {"imageAttachmentViewModel": {"commentImageAttachmentViewModel": {"image": {"sources": [{"url": "https://media.tenor.com/a.webp", "width": 100, "height": 50}]}}}}}}"#,
        ].joined(separator: ",")
        let json = commentsResponse(items: thread("K1", surface: #", "commentSurfaceKey": "SURF""#), mutations: mutations)
        let gif = try #require(WatchParser.comments(from: json).comments.first?.gif)
        #expect(gif.width == 100)
        #expect(gif.height == 50)
    }

    @Test func aSurfaceWithoutAnImageIsNotAGif() throws {
        let mutations = [
            commentMutations("K1", id: "c1"),
            #"{"entityKey": "SURF", "payload": {"commentSurfaceEntityPayload": {"voiceReplyContainerViewModel": {}}}}"#,
        ].joined(separator: ",")
        let json = commentsResponse(items: thread("K1", surface: #", "commentSurfaceKey": "SURF""#), mutations: mutations)
        #expect(try #require(WatchParser.comments(from: json).comments.first).gif == nil)
    }

    // MARK: Posting

    @Test func postedTopLevelComment() {
        let json = J(#"""
        {"actions": [{"runAttestationCommand": {}}, {"createCommentAction": {"contents": \#(thread("NEW"))}}],
         "frameworkUpdates": {"entityBatchUpdate": {"mutations": [\#(commentMutations("NEW", id: "posted1", text: "Mine"))]}}}
        """#)
        let c = WatchParser.postedComment(from: json)
        #expect(c?.id == "posted1")
        #expect(c?.text == "Mine")
    }

    @Test func postedReply() {
        let json = J(#"""
        {"actions": [{"createCommentReplyAction": {"contents": {"commentViewModel": {"commentKey": "NEWR"}}}}],
         "frameworkUpdates": {"entityBatchUpdate": {"mutations": [\#(commentMutations("NEWR", id: "reply1"))]}}}
        """#)
        #expect(WatchParser.postedComment(from: json)?.id == "reply1")
    }

    @Test func aResponseWithoutACommentPostsNothing() {
        #expect(WatchParser.postedComment(from: J(#"{"actions": [{"openPopupAction": {}}]}"#)) == nil)
        #expect(WatchParser.postedComment(from: J("{}")) == nil)
    }

    // MARK: Action results

    @Test func successIsNotAFailure() {
        #expect(WatchParser.actionFailure(in: J(#"{"actionResult": {"status": "STATUS_SUCCEEDED"}}"#)) == nil)
        #expect(WatchParser.actionFailure(in: J(#"{"actionResults": [{"status": "STATUS_SUCCEEDED"}]}"#)) == nil)
        #expect(WatchParser.actionFailure(in: J("{}")) == nil)
    }

    @Test func aFailureCarriesYouTubesMessage() {
        let json = J(#"{"actionResult": {"status": "STATUS_FAILED", "feedback": {"runs": [{"text": "Comments are turned off."}]}}}"#)
        #expect(WatchParser.actionFailure(in: json) == "Comments are turned off.")
    }

    @Test func aFailureWithoutAMessageStillFails() {
        #expect(WatchParser.actionFailure(in: J(#"{"actionResults": [{"status": "STATUS_FAILED"}]}"#)) == "YouTube refused the request.")
    }

    // MARK: Playlists

    @Test func playlistOptions() {
        let json = J(#"""
        {"contents": [{"addToPlaylistRenderer": {"playlists": [
          {"playlistAddToOptionRenderer": {"playlistId": "WL", "title": {"simpleText": "Watch later"}, "containsSelectedVideos": "ALL", "privacy": "PRIVATE"}},
          {"playlistAddToOptionRenderer": {"playlistId": "PL1", "title": {"simpleText": "Music"}, "containsSelectedVideos": "NONE", "privacy": "PUBLIC"}},
          {"playlistAddToOptionRenderer": {"playlistId": "PL2", "title": {"simpleText": "Some"}, "containsSelectedVideos": "SOME", "privacy": "UNLISTED"}},
          {"playlistAddToOptionRenderer": {"title": {"simpleText": "No id"}}},
          {"playlistAddToOptionRenderer": {"playlistId": "PL3"}}
        ]}}]}
        """#)
        let options = WatchParser.playlistOptions(from: json)
        #expect(options == [
            PlaylistOption(id: "WL", title: "Watch later", containsVideo: true, isPrivate: true),
            PlaylistOption(id: "PL1", title: "Music", containsVideo: false, isPrivate: false),
            PlaylistOption(id: "PL2", title: "Some", containsVideo: false, isPrivate: false),
        ])
        #expect(options[0].isWatchLater)
        #expect(!options[1].isWatchLater)
    }

    // MARK: Related continuation

    @Test func relatedPage() {
        let json = J(#"""
        {"onResponseReceivedEndpoints": [{"appendContinuationItemsAction": {"continuationItems": [
          {"lockupViewModel": {"contentId": "r1", "metadata": {"lockupMetadataViewModel": {"title": {"content": "R1"}}}}},
          {"lockupViewModel": {"contentId": "r2", "metadata": {"lockupMetadataViewModel": {"title": {"content": "R2"}}}}},
          {"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "MORE"}}}}
        ]}}]}
        """#)
        let page = WatchParser.relatedPage(from: json)
        #expect(page.videos.map(\.id) == ["r1", "r2"])
        #expect(page.continuation == "MORE")
    }

    @Test func theLastRelatedPageHasNoContinuation() {
        let json = J(#"""
        {"onResponseReceivedEndpoints": [{"appendContinuationItemsAction": {"continuationItems": [
          {"lockupViewModel": {"contentId": "r1", "metadata": {"lockupMetadataViewModel": {"title": {"content": "R1"}}}}}
        ]}}]}
        """#)
        let page = WatchParser.relatedPage(from: json)
        #expect(page.videos.map(\.id) == ["r1"])
        #expect(page.continuation == nil)
    }
}
