import SwiftUI

/// The comments entry on the watch screen: the count and the top comment; a tap opens them all.
struct YouTubeCommentsCard: View {
    let model: YouTubeCommentsModel
    @State private var isPresented = false

    var body: some View {
        Button { self.isPresented = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Comments").font(.subheadline.weight(.semibold))
                    if let count = self.model.countText.flatMap(Self.number(in:)) {
                        Text(count).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                switch self.model.phase {
                case .idle, .loading:
                    ProgressView().controlSize(.small)
                case .failed:
                    Text("Comments couldn't be loaded.").font(.subheadline).foregroundStyle(.secondary)
                case .loaded:
                    if let first = self.model.comments.first {
                        HStack(alignment: .top, spacing: 8) {
                            CommentAvatar(url: first.authorAvatarURL, size: 24)
                            Text(first.text)
                                .font(.subheadline)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    } else {
                        Text("No comments yet.").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: self.model.videoId) { await self.model.load() }
        .sheet(isPresented: self.$isPresented) {
            YouTubeCommentsSheet(model: self.model)
        }
    }

    /// "2,462,960 Comments" → "2,462,960": the title already says what it counts.
    static func number(in countText: String) -> String? {
        let number = countText.prefix { $0.isNumber || $0 == "," || $0 == "." || $0 == " " || $0 == "\u{202F}" || $0 == "\u{00A0}" }
            .trimmingCharacters(in: .whitespaces)
        return number.isEmpty ? countText : number
    }
}

/// All the comments, with the sort and each thread's replies. Signed in: rate, reply, write in
/// the box at the bottom, and swipe (or right-click) the account's own comments to edit or
/// delete them.
struct YouTubeCommentsSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let model: YouTubeCommentsModel

    /// What the box at the bottom does.
    private enum Mode {
        case comment
        case reply(to: YouTubeComment, root: YouTubeComment)
        case edit(YouTubeComment)
    }

    @State private var draft = ""
    @State private var mode: Mode = .comment
    @State private var isSending = false
    @State private var pendingDeletion: YouTubeComment?
    /// Shift-Return was pressed: the next new line is kept.
    @State private var keepsNextNewline = false
    @FocusState private var isComposing: Bool

    private var isSignedIn: Bool { self.environment.auth.state == .signedIn }

    var body: some View {
        NavigationStack {
            List {
                if !self.model.sorts.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(self.model.sorts) { sort in
                            FilterChip(title: LocalizedStringKey(sort.title), isSelected: sort.isSelected) {
                                Task { await self.model.select(sort) }
                            }
                        }
                    }
                    .commentListRow()
                }
                self.content
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .bottom) {
                if self.isSignedIn, self.model.createCommentParams != nil || self.isEditing {
                    self.composer
                }
            }
            .navigationTitle(Text("Comments"))
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { self.dismiss() }
                }
            }
            .confirmationDialog(
                Text("Delete this comment?"),
                isPresented: Binding(get: { self.pendingDeletion != nil }, set: { if !$0 { self.pendingDeletion = nil } }),
                titleVisibility: .visible,
                presenting: self.pendingDeletion
            ) { comment in
                Button("Delete", role: .destructive) { self.delete(comment) }
            }
        }
        #if os(macOS)
        .frame(width: 560, height: 680)
        #else
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
        .task { await self.model.load() }
    }

    @ViewBuilder
    private var content: some View {
        switch self.model.phase {
        case .idle, .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 200).commentListRow()
        case let .failed(message):
            LoadFailureView(message: message) { Task { await self.model.load() } }.commentListRow()
        case .loaded:
            if self.model.comments.isEmpty {
                ContentUnavailableView("No comments yet.", systemImage: "text.bubble").commentListRow()
            } else {
                ForEach(self.model.comments) { comment in
                    self.row(comment, root: comment)
                        .task { await self.model.loadMoreIfNeeded(after: comment) }
                    self.thread(of: comment)
                }
                if self.model.isLoadingMore {
                    ProgressView().frame(maxWidth: .infinity).commentListRow()
                }
            }
        }
    }

    /// A comment (or a reply), with its own swipe and context actions.
    private func row(_ comment: YouTubeComment, root: YouTubeComment, isReply: Bool = false) -> some View {
        CommentRow(
            comment: comment,
            avatarSize: isReply ? 24 : 32,
            canAct: self.isSignedIn,
            onRate: { rating in
                Task {
                    do {
                        try await self.model.rate(comment, rating)
                    } catch {
                        self.environment.player.showNotice(String(localized: "Couldn't update the rating"))
                    }
                }
            },
            onReply: comment.replyParams == nil || !self.isSignedIn ? nil : {
                self.mode = .reply(to: comment, root: root)
                self.isComposing = true
            }
        )
        .padding(.leading, isReply ? 44 : 0)
        .commentListRow()
        // Swipe left: delete (red). Swipe right: edit.
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if comment.isOwn, comment.deleteAction != nil {
                Button("Delete", systemImage: "trash", role: .destructive) { self.pendingDeletion = comment }
                    .tint(.red)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if comment.isOwn, comment.editParams != nil {
                Button("Edit", systemImage: "pencil") { self.startEditing(comment) }
                    .tint(.blue)
            }
        }
        .contextMenu {
            if comment.isOwn, comment.editParams != nil {
                Button("Edit", systemImage: "pencil") { self.startEditing(comment) }
            }
            if comment.isOwn, comment.deleteAction != nil {
                Button("Delete", systemImage: "trash", role: .destructive) { self.pendingDeletion = comment }
            }
            Button("Copy", systemImage: "doc.on.doc") { Platform.copyToPasteboard(comment.text) }
        }
    }

    /// "705 replies" opens the thread; its replies follow, indented, with "Show more replies".
    @ViewBuilder
    private func thread(of comment: YouTubeComment) -> some View {
        let replies = self.model.replies[comment.id]
        if let replies, !replies.comments.isEmpty {
            if comment.replyCountText != nil {
                Button("Hide replies", systemImage: "chevron.up") { self.model.hideReplies(of: comment) }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .padding(.leading, 44)
                    .commentListRow()
            }
            ForEach(replies.comments) { reply in
                self.row(reply, root: comment, isReply: true)
            }
            if replies.continuation != nil {
                self.repliesButton(Text("Show more replies"), comment: comment, isLoading: replies.isLoading)
            }
        } else if let count = comment.replyCountText {
            self.repliesButton(Text("\(count) replies"), comment: comment, isLoading: replies?.isLoading == true)
        }
    }

    private func repliesButton(_ title: Text, comment: YouTubeComment, isLoading: Bool) -> some View {
        Button {
            Task { await self.model.loadReplies(of: comment) }
        } label: {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.down")
                }
                title
            }
            .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .disabled(isLoading)
        .padding(.leading, 44)
        .commentListRow()
    }

    // MARK: - Box

    private var isEditing: Bool {
        if case .edit = self.mode { true } else { false }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let banner = self.banner {
                HStack(spacing: 6) {
                    banner
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Cancel", systemImage: "xmark.circle.fill", action: self.resetBox)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                CommentAvatar(url: self.model.accountAvatarURL, size: 28)
                TextField(self.placeholder, text: self.$draft, axis: .vertical)
                    .lineLimit(1 ... 6)
                    .textFieldStyle(.plain)
                    .focused(self.$isComposing)
                    .submitLabel(.send)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    // Return sends; Shift-Return (or Option-Return) starts a new line. The field's
                    // own handling of those keys ends editing on macOS, so the line is added here.
                    .onKeyPress(.return, phases: .down) { press in
                        if press.modifiers.contains(.shift) || press.modifiers.contains(.option) {
                            self.keepsNextNewline = true
                            self.draft.append("\n")
                            return .handled
                        }
                        self.send()
                        return .handled
                    }
                    #if os(iOS)
                    // The on-screen keyboard's Send key types a new line into a vertical field.
                    .onChange(of: self.draft) { old, new in
                        if self.keepsNextNewline {
                            self.keepsNextNewline = false
                            return
                        }
                        guard new.count == old.count + 1,
                              new.filter({ $0 == "\n" }).count == old.filter({ $0 == "\n" }).count + 1
                        else { return }
                        self.draft = old
                        self.send()
                    }
                    #endif
                Button(action: self.send) {
                    if self.isSending {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: self.isEditing ? "checkmark.circle.fill" : "arrow.up.circle.fill").font(.title2)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .disabled(self.trimmedDraft.isEmpty || self.isSending)
                .accessibilityLabel(self.isEditing ? Text("Save") : Text("Send"))
            }
        }
        .padding(.horizontal, AdaptiveLayout.horizontalPadding)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var banner: Text? {
        switch self.mode {
        case .comment: nil
        case let .reply(comment, _): Text("Replying to \(comment.author)")
        case .edit: Text("Editing your comment")
        }
    }

    private var placeholder: LocalizedStringKey {
        switch self.mode {
        case .comment: "Add a comment…"
        case .reply: "Add a reply…"
        case .edit: "Edit your comment…"
        }
    }

    private var trimmedDraft: String { self.draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func startEditing(_ comment: YouTubeComment) {
        self.mode = .edit(comment)
        self.draft = comment.text
        self.isComposing = true
    }

    private func resetBox() {
        self.mode = .comment
        self.draft = ""
    }

    private func send() {
        let text = self.trimmedDraft
        guard !text.isEmpty, !self.isSending else { return }
        let mode = self.mode
        self.isSending = true
        Task {
            defer { self.isSending = false }
            do {
                switch mode {
                case .comment: try await self.model.post(text)
                case let .reply(comment, root): try await self.model.reply(text, to: comment, inThread: root)
                case let .edit(comment): try await self.model.edit(comment, text: text)
                }
                self.resetBox()
                self.isComposing = false
            } catch {
                self.environment.player.showNotice(String(localized: "Couldn't post the comment"))
            }
        }
    }

    private func delete(_ comment: YouTubeComment) {
        Task {
            do {
                try await self.model.delete(comment)
            } catch {
                self.environment.player.showNotice(String(localized: "Couldn't delete the comment"))
            }
        }
    }
}

private extension View {
    /// A list row that looks like the rest of the sheet: no separator, the sheet's margins.
    func commentListRow() -> some View {
        self
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 7, leading: AdaptiveLayout.horizontalPadding, bottom: 7, trailing: AdaptiveLayout.horizontalPadding))
    }
}

/// One comment: avatar, author and date, text, then like / dislike / reply.
private struct CommentRow: View {
    let comment: YouTubeComment
    var avatarSize: CGFloat = 32
    /// Signed in: the rating buttons act.
    var canAct = false
    var onRate: (YouTubeCommentRating) -> Void = { _ in }
    var onReply: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CommentAvatar(url: self.comment.authorAvatarURL, size: self.avatarSize)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(self.comment.author)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, self.comment.isCreator ? 6 : 0)
                        .padding(.vertical, self.comment.isCreator ? 2 : 0)
                        .background(self.comment.isCreator ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: Capsule())
                    if let date = self.comment.publishedText {
                        Text(date).font(.caption).foregroundStyle(.secondary)
                    }
                    if self.comment.isEdited {
                        Text("(edited)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                // Custom emojis are images: a comment made only of them has no text.
                if !self.comment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(self.comment.text)
                        .font(.subheadline)
                        .textSelection(.enabled)
                }
                self.toolbar
            }
            Spacer(minLength: 0)
        }
    }

    private var toolbar: some View {
        let rating = self.comment.rating
        let acts = self.canAct && rating != nil
        return HStack(spacing: 16) {
            Button { self.onRate(.like) } label: {
                Label(
                    self.comment.displayedLikeCount ?? "",
                    systemImage: rating == .like ? "hand.thumbsup.fill" : "hand.thumbsup"
                )
                .labelStyle(CountLabelStyle(hasCount: self.comment.displayedLikeCount != nil))
            }
            .disabled(!acts)
            .accessibilityLabel(Text("Like"))
            .accessibilityValue(Text(self.comment.displayedLikeCount ?? ""))
            if acts {
                Button { self.onRate(.dislike) } label: {
                    Image(systemName: rating == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                }
                .accessibilityLabel(Text("Dislike"))
                if let reply = self.onReply {
                    Button("Reply", action: reply)
                        .font(.caption.weight(.semibold))
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .buttonStyle(.plain)
    }
}

/// Icon then count, or the icon alone.
private struct CountLabelStyle: LabelStyle {
    let hasCount: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            if self.hasCount { configuration.title }
        }
    }
}

private struct CommentAvatar: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: self.url) { phase in
            if case let .success(image) = phase {
                image.resizable().scaledToFill()
            } else {
                Circle().fill(.quaternary)
            }
        }
        .frame(width: self.size, height: self.size)
        .clipShape(Circle())
    }
}
