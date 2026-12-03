import Foundation

// From kaset: Services/API/Parsers/YouTube/YouTubeCommentsParser.swift (entity payloads, view
// models for order and threads, toolbar action tokens, legacy renderers). Spool adds the header
// (count, sorts, comment box), the account's rating, reply params and the "Show more replies"
// button token.

/// Parses comment pages: `next` called with the comments section's token, a sort's token, or a
/// thread's replies token.
///
/// The text of each comment is a `commentEntityPayload` in `frameworkUpdates`; the order and the
/// threads come from the `commentThreadRenderer` / `commentViewModel` items of the response's
/// `continuationItems`, which point at the payloads by `commentKey`. Older responses inline
/// `commentRenderer`s instead.
enum YouTubeCommentsParser {
    static func parse(_ data: [String: Any]) -> YouTubeCommentsPage {
        let items = self.continuationItems(of: data)
        var comments = self.commentsFromEntityPayloads(data, items: items)
        if comments.isEmpty { comments = self.commentsFromLegacyRenderers(items) }
        let header = items.lazy.compactMap { $0["commentsHeaderRenderer"] as? [String: Any] }.first
        let box = (header?["createRenderer"] as? [String: Any])?["commentSimpleboxRenderer"] as? [String: Any]
        return YouTubeCommentsPage(
            comments: comments,
            continuation: self.nextPageToken(in: items),
            countText: YouTubeItemParser.text(from: header?["countText"]),
            sorts: self.sorts(of: header),
            createCommentParams: box.flatMap {
                ResponseTreeSearch.firstDictionary(named: "createCommentEndpoint", in: $0)?["createCommentParams"] as? String
            },
            accountAvatarURL: YouTubeItemParser.thumbnailURL(fromThumbnail: box?["authorThumbnail"])
        )
    }

    /// The comment a `comment/create_comment` (or `create_comment_reply`) answer holds: same
    /// payloads as a page, under its own actions.
    static func createdComment(in data: [String: Any]) -> YouTubeComment? {
        let mutations = self.mutations(of: data)
        let payloads = self.payloads(in: mutations)
        for viewModel in ResponseTreeSearch.dictionaries(named: "commentViewModel", in: data) {
            guard let inner = self.innerViewModel(of: viewModel) else { continue }
            if let comment = self.comment(from: inner, payloads: payloads, repliesContinuation: nil) { return comment }
        }
        return payloads.comments.values.lazy.compactMap { self.comment(from: $0, repliesContinuation: nil) }.first
    }

    /// The comments section's token on the watch page (`next` with the video id): the
    /// `itemSectionRenderer` whose `sectionIdentifier` is `comment-item-section`.
    static func entryToken(in data: Any) -> String? {
        for section in ResponseTreeSearch.dictionaries(named: "itemSectionRenderer", in: data)
            where section["sectionIdentifier"] as? String == "comment-item-section"
        {
            for item in section["contents"] as? [[String: Any]] ?? [] {
                if let token = YouTubeFeedParser.continuationToken(in: item) { return token }
            }
        }
        return nil
    }

    // MARK: - Items

    /// Every `continuationItems` of the response's endpoints, in order (the header comes in its
    /// own endpoint on the first page).
    private static func continuationItems(of data: [String: Any]) -> [[String: Any]] {
        let endpoints = data["onResponseReceivedEndpoints"] as? [[String: Any]]
            ?? data["onResponseReceivedActions"] as? [[String: Any]]
            ?? []
        return endpoints.flatMap { endpoint -> [[String: Any]] in
            let container = endpoint["reloadContinuationItemsCommand"] as? [String: Any]
                ?? endpoint["appendContinuationItemsAction"] as? [String: Any]
            return container?["continuationItems"] as? [[String: Any]] ?? []
        }
    }

    /// The last continuation item's token: a plain endpoint (next comments) or a "Show more
    /// replies" button (next replies).
    private static func nextPageToken(in items: [[String: Any]]) -> String? {
        guard let item = items.last?["continuationItemRenderer"] as? [String: Any] else { return nil }
        if let token = YouTubeFeedParser.token(fromContinuationItem: item) { return token }
        let command = ((item["button"] as? [String: Any])?["buttonRenderer"] as? [String: Any])?["command"]
            as? [String: Any]
        return (command?["continuationCommand"] as? [String: Any])?["token"] as? String
    }

    private static func sorts(of header: [String: Any]?) -> [YouTubeCommentSort] {
        let menu = (header?["sortMenu"] as? [String: Any])?["sortFilterSubMenuRenderer"] as? [String: Any]
        let entries = menu?["subMenuItems"] as? [[String: Any]] ?? []
        return entries.compactMap { entry in
            guard let title = entry["title"] as? String,
                  let token = ((entry["serviceEndpoint"] as? [String: Any])?["continuationCommand"]
                      as? [String: Any])?["token"] as? String
            else { return nil }
            return YouTubeCommentSort(title: title, continuation: token, isSelected: entry["selected"] as? Bool == true)
        }
    }

    // MARK: - Entity payloads

    /// The payloads a page's view models point at: comments, toolbar actions, ratings.
    private struct Payloads {
        var comments: [String: [String: Any]] = [:]
        var surfaces: [String: [String: Any]] = [:]
        var states: [String: String] = [:]
    }

    private static func mutations(of data: [String: Any]) -> [[String: Any]] {
        ((data["frameworkUpdates"] as? [String: Any])?["entityBatchUpdate"] as? [String: Any])?["mutations"]
            as? [[String: Any]] ?? []
    }

    private static func payloads(in mutations: [[String: Any]]) -> Payloads {
        var payloads = Payloads()
        for mutation in mutations {
            guard let key = mutation["entityKey"] as? String,
                  let payload = mutation["payload"] as? [String: Any]
            else { continue }
            if let comment = payload["commentEntityPayload"] as? [String: Any] {
                payloads.comments[key] = comment
            } else if let surface = payload["engagementToolbarSurfaceEntityPayload"] as? [String: Any] {
                payloads.surfaces[key] = surface
            } else if let state = payload["engagementToolbarStateEntityPayload"] as? [String: Any],
                      let like = state["likeState"] as? String
            {
                payloads.states[key] = like
            }
        }
        return payloads
    }

    private static func commentsFromEntityPayloads(_ data: [String: Any], items: [[String: Any]]) -> [YouTubeComment] {
        let payloads = self.payloads(in: self.mutations(of: data))
        guard !payloads.comments.isEmpty else { return [] }

        var comments: [YouTubeComment] = []
        for item in items {
            if let thread = item["commentThreadRenderer"] as? [String: Any] {
                guard let viewModel = self.innerViewModel(of: thread["commentViewModel"]) else { continue }
                let replies = (thread["replies"] as? [String: Any]).flatMap { replies in
                    ResponseTreeSearch.firstDictionary(named: "continuationCommand", in: replies)?["token"] as? String
                }
                if let comment = self.comment(from: viewModel, payloads: payloads, repliesContinuation: replies) {
                    comments.append(comment)
                }
            } else if let viewModel = self.innerViewModel(of: item["commentViewModel"]),
                      let comment = self.comment(from: viewModel, payloads: payloads, repliesContinuation: nil)
            {
                comments.append(comment)
            }
        }
        return comments
    }

    /// `commentViewModel` sometimes wraps another `commentViewModel`.
    private static func innerViewModel(of value: Any?) -> [String: Any]? {
        guard let dict = value as? [String: Any] else { return nil }
        if let inner = dict["commentViewModel"] as? [String: Any], inner["commentKey"] != nil { return inner }
        return dict["commentKey"] != nil ? dict : nil
    }

    /// A comment from its view model: the text from `commentKey`, the actions from
    /// `toolbarSurfaceKey`, the account's rating from `toolbarStateKey`.
    private static func comment(
        from viewModel: [String: Any],
        payloads: Payloads,
        repliesContinuation: String?
    ) -> YouTubeComment? {
        guard let key = viewModel["commentKey"] as? String, let payload = payloads.comments[key],
              var comment = self.comment(from: payload, repliesContinuation: repliesContinuation)
        else { return nil }
        if let surface = (viewModel["toolbarSurfaceKey"] as? String).flatMap({ payloads.surfaces[$0] }) {
            comment.likeAction = self.actionToken(surface["likeCommand"])
            comment.unlikeAction = self.actionToken(surface["unlikeCommand"])
            comment.dislikeAction = self.actionToken(surface["dislikeCommand"])
            comment.undislikeAction = self.actionToken(surface["undislikeCommand"])
            comment.replyParams = (surface["replyCommand"]).flatMap {
                ResponseTreeSearch.firstDictionary(named: "createCommentReplyEndpoint", in: $0)?["createReplyParams"] as? String
            }
            if let menu = surface["menuCommand"] {
                self.readOwnActions(of: menu, into: &comment)
            }
        }
        let stateKey = viewModel["toolbarStateKey"] as? String
            ?? (payload["properties"] as? [String: Any])?["toolbarStateKey"] as? String
        if let state = stateKey.flatMap({ payloads.states[$0] }) {
            comment.rating = YouTubeCommentRating(rawValue: state)
        }
        return comment
    }

    /// The comment's "⋮" menu (`menuEndpoint.menu.menuRenderer.items`). On someone else's comment
    /// it only reports; on the account's own it edits (`updateCommentEndpoint` or
    /// `updateCommentReplyEndpoint`, inside the edit dialog) and deletes (a
    /// `performCommentActionEndpoint`, possibly behind a confirmation).
    private static func readOwnActions(of menu: Any, into comment: inout YouTubeComment) {
        if let update = ResponseTreeSearch.firstDictionary(named: "updateCommentEndpoint", in: menu) {
            comment.editParams = update["updateCommentParams"] as? String
        } else if let update = ResponseTreeSearch.firstDictionary(named: "updateCommentReplyEndpoint", in: menu) {
            comment.editParams = update["updateReplyParams"] as? String
            comment.isReply = true
        }
        comment.deleteAction = ResponseTreeSearch.firstDictionary(named: "performCommentActionEndpoint", in: menu)?["action"]
            as? String
    }

    /// `…Command.innertubeCommand.performCommentActionEndpoint.action`.
    private static func actionToken(_ command: Any?) -> String? {
        guard let command else { return nil }
        return ResponseTreeSearch.firstDictionary(named: "performCommentActionEndpoint", in: command)?["action"] as? String
    }

    private static func comment(from payload: [String: Any], repliesContinuation: String?) -> YouTubeComment? {
        let properties = payload["properties"] as? [String: Any]
        let author = payload["author"] as? [String: Any]
        let toolbar = payload["toolbar"] as? [String: Any]
        guard let id = properties?["commentId"] as? String,
              let text = (properties?["content"] as? [String: Any])?["content"] as? String,
              let name = author?["displayName"] as? String
        else { return nil }
        func count(_ key: String) -> String? {
            (toolbar?[key] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        }
        let replies = (toolbar?["replyCount"] as? String).flatMap { $0.isEmpty || $0 == "0" ? nil : $0 }
        var comment = YouTubeComment(
            id: id,
            author: name,
            authorAvatarURL: (author?["avatarThumbnailUrl"] as? String).flatMap(URL.init(string:)),
            authorChannelId: author?["channelId"] as? String,
            text: text,
            publishedText: properties?["publishedTime"] as? String,
            likeCountText: count("likeCountNotliked"),
            likedCountText: count("likeCountLiked"),
            replyCountText: repliesContinuation == nil ? nil : replies,
            isCreator: author?["isCreator"] as? Bool == true,
            repliesContinuation: repliesContinuation
        )
        comment.isOwn = author?["isCurrentUser"] as? Bool == true
        if let level = properties?["replyLevel"] as? Int, level > 0 { comment.isReply = true }
        return comment
    }

    // MARK: - Legacy renderers

    private static func commentsFromLegacyRenderers(_ items: [[String: Any]]) -> [YouTubeComment] {
        ResponseTreeSearch.dictionaries(named: "commentRenderer", in: items).compactMap { renderer in
            guard let id = renderer["commentId"] as? String,
                  let text = YouTubeItemParser.text(from: renderer["contentText"]),
                  let author = YouTubeItemParser.text(from: renderer["authorText"])
            else { return nil }
            let endpoint = (renderer["authorEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any]
            return YouTubeComment(
                id: id,
                author: author,
                authorAvatarURL: YouTubeItemParser.thumbnailURL(fromThumbnail: renderer["authorThumbnail"]),
                authorChannelId: endpoint?["browseId"] as? String,
                text: text,
                publishedText: YouTubeItemParser.text(from: renderer["publishedTimeText"]),
                likeCountText: YouTubeItemParser.text(from: renderer["voteCount"]),
                replyCountText: nil,
                isCreator: false,
                repliesContinuation: nil
            )
        }
    }
}
