import Observation
import SwiftUI

/// The comments of one video: the first page as soon as the watch screen asks, the next pages
/// on scroll, a sort, and each thread's replies on demand.
@MainActor
@Observable
final class YouTubeCommentsModel {
    enum Phase: Equatable {
        case idle, loading, loaded, failed(String)
    }

    /// A thread's replies, loaded when it is opened.
    struct Replies: Equatable {
        var comments: [YouTubeComment] = []
        var continuation: String?
        var isLoading = false
    }

    let videoId: String
    private(set) var phase: Phase = .idle
    private(set) var comments: [YouTubeComment] = []
    private(set) var countText: String?
    private(set) var sorts: [YouTubeCommentSort] = []
    private(set) var replies: [String: Replies] = [:]
    private(set) var isLoadingMore = false
    /// Params to post a comment; `nil` for a guest or when comments are closed.
    private(set) var createCommentParams: String?
    private(set) var accountAvatarURL: URL?

    private let client: YouTubeClient
    private let entryToken: String
    private var continuation: String?
    private var loadTask: Task<Void, Never>?
    /// Bumped by a sort change: an older page is not applied.
    private var generation = 0

    init(videoId: String, entryToken: String, client: YouTubeClient) {
        self.videoId = videoId
        self.entryToken = entryToken
        self.client = client
    }

    var selectedSort: YouTubeCommentSort? { self.sorts.first(where: \.isSelected) }

    /// The first page, once (a failure can be retried).
    func load() async {
        if let loadTask {
            await loadTask.value
            return
        }
        guard self.phase == .idle || self.isFailed else { return }
        await self.reload(with: self.entryToken)
    }

    func select(_ sort: YouTubeCommentSort) async {
        guard !sort.isSelected else { return }
        self.comments = []
        self.replies = [:]
        await self.reload(with: sort.continuation)
    }

    func loadMoreIfNeeded(after comment: YouTubeComment) async {
        guard let token = self.continuation, !self.isLoadingMore, self.comments.last?.id == comment.id else { return }
        let generation = self.generation
        self.isLoadingMore = true
        defer { self.isLoadingMore = false }
        guard let page = try? await self.client.comments(token), generation == self.generation else { return }
        let known = Set(self.comments.map(\.id))
        self.comments += page.comments.filter { !known.contains($0.id) }
        self.continuation = page.continuation
    }

    /// The first replies of a thread, then more each time.
    func loadReplies(of comment: YouTubeComment) async {
        var state = self.replies[comment.id] ?? Replies()
        guard !state.isLoading,
              let token = state.comments.isEmpty ? comment.repliesContinuation : state.continuation
        else { return }
        state.isLoading = true
        self.replies[comment.id] = state
        let page = try? await self.client.comments(token)
        state.isLoading = false
        if let page {
            let known = Set(state.comments.map(\.id))
            state.comments += page.comments.filter { !known.contains($0.id) }
            state.continuation = page.continuation
        }
        self.replies[comment.id] = state
    }

    func hideReplies(of comment: YouTubeComment) {
        self.replies[comment.id] = nil
    }

    private func reload(with token: String) async {
        self.generation += 1
        let generation = self.generation
        if self.comments.isEmpty { self.phase = .loading }
        // Owned by the model: a rebuild of the calling view must not cancel it.
        let task = Task {
            do {
                let page = try await self.client.comments(token)
                guard generation == self.generation else { return }
                self.comments = page.comments
                self.continuation = page.continuation
                if page.countText != nil { self.countText = page.countText }
                if !page.sorts.isEmpty { self.sorts = page.sorts }
                if page.createCommentParams != nil {
                    self.createCommentParams = page.createCommentParams
                    self.accountAvatarURL = page.accountAvatarURL
                }
                self.phase = .loaded
            } catch {
                guard generation == self.generation else { return }
                if !(error is CancellationError) { self.phase = .failed(error.localizedDescription) }
            }
            self.loadTask = nil
        }
        self.loadTask = task
        await task.value
    }

    // MARK: - Account actions

    /// Likes or dislikes a comment, or clears the rating (the same choice again): shown at once,
    /// put back if YouTube refuses.
    func rate(_ comment: YouTubeComment, _ rating: YouTubeCommentRating) async throws {
        guard let current = comment.rating else { return }
        let target: YouTubeCommentRating = current == rating ? .indifferent : rating
        let action: String? = switch (current, target) {
        case (_, .like): comment.likeAction
        case (_, .dislike): comment.dislikeAction
        case (.like, .indifferent): comment.unlikeAction
        case (.dislike, .indifferent): comment.undislikeAction
        default: nil
        }
        guard let action else { return }
        self.update(comment.id) { $0.rating = target }
        do {
            try await self.client.performCommentAction(action)
        } catch {
            self.update(comment.id) { $0.rating = current }
            throw error
        }
    }

    /// Posts a comment; it shows first.
    func post(_ text: String) async throws {
        guard let params = self.createCommentParams else { return }
        let posted = try await self.client.postComment(text, params: params)
        self.comments.insert(self.ownComment(posted, text: text), at: 0)
    }

    /// Replies in a thread (to its comment or to one of its replies); the reply shows at the
    /// end of the open thread.
    func reply(_ text: String, to comment: YouTubeComment, inThread root: YouTubeComment) async throws {
        guard let params = comment.replyParams else { return }
        let posted = try await self.client.postReply(text, params: params)
        var state = self.replies[root.id] ?? Replies()
        state.comments.append(self.ownComment(posted, text: text))
        self.replies[root.id] = state
    }

    /// Deletes the account's comment (or reply): gone at once, put back if YouTube refuses.
    func delete(_ comment: YouTubeComment) async throws {
        guard let action = comment.deleteAction else { return }
        let removed = self.remove(comment.id)
        do {
            try await self.client.performCommentAction(action)
        } catch {
            if let removed { self.restore(removed) }
            throw error
        }
    }

    /// Changes the text of the account's comment (or reply).
    func edit(_ comment: YouTubeComment, text: String) async throws {
        guard let params = comment.editParams else { return }
        try await self.client.editComment(text, params: params, isReply: comment.isReply)
        self.update(comment.id) {
            $0.text = text
            $0.isEdited = true
        }
    }

    /// Where a removed comment was, to put it back.
    private struct Removal {
        let comment: YouTubeComment
        let index: Int
        /// The thread it was a reply in; `nil` for a comment of the list.
        let root: String?
    }

    private func remove(_ id: String) -> Removal? {
        if let index = self.comments.firstIndex(where: { $0.id == id }) {
            return Removal(comment: self.comments.remove(at: index), index: index, root: nil)
        }
        for (root, var state) in self.replies {
            guard let index = state.comments.firstIndex(where: { $0.id == id }) else { continue }
            let comment = state.comments.remove(at: index)
            self.replies[root] = state
            return Removal(comment: comment, index: index, root: root)
        }
        return nil
    }

    private func restore(_ removal: Removal) {
        if let root = removal.root {
            var state = self.replies[root] ?? Replies()
            state.comments.insert(removal.comment, at: min(removal.index, state.comments.count))
            self.replies[root] = state
        } else {
            self.comments.insert(removal.comment, at: min(removal.index, self.comments.count))
        }
    }

    /// What was just posted, when YouTube's answer does not carry it.
    private func localComment(_ text: String) -> YouTubeComment {
        YouTubeComment(
            id: "local-\(UUID().uuidString)",
            author: String(localized: "You"),
            authorAvatarURL: self.accountAvatarURL,
            authorChannelId: nil,
            text: text,
            publishedText: String(localized: "Just now"),
            likeCountText: nil,
            replyCountText: nil,
            isCreator: false,
            repliesContinuation: nil
        )
    }

    /// A comment posted from here: it is the account's, so it can at least be removed from the
    /// list once YouTube's answer gives its actions.
    private func ownComment(_ comment: YouTubeComment?, text: String) -> YouTubeComment {
        var comment = comment ?? self.localComment(text)
        comment.isOwn = true
        return comment
    }

    /// Changes a comment wherever it is: in the list or in an open thread.
    private func update(_ id: String, _ change: (inout YouTubeComment) -> Void) {
        if let index = self.comments.firstIndex(where: { $0.id == id }) {
            change(&self.comments[index])
            return
        }
        for (root, var state) in self.replies {
            guard let index = state.comments.firstIndex(where: { $0.id == id }) else { continue }
            change(&state.comments[index])
            self.replies[root] = state
            return
        }
    }

    private var isFailed: Bool {
        if case .failed = self.phase { true } else { false }
    }
}
