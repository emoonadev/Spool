import SwiftUI
import WebKit

/// Shows the video player's web view. One web view can only live in one place, so each surface
/// is a container that takes the web view in:
/// - only a container that is in a window may take it. SwiftUI keeps (and still updates)
///   containers that left the screen, and a page held by one of them never loads its media;
/// - a visible surface (the watch screen) always takes it;
/// - the hidden host in `RootView` only takes it back when no on-screen container holds it, so a
///   re-render of the root never steals it from the watch screen.
/// Moving the view keeps the page, and playback, running.
struct YouTubeVideoSurface: View {
    let player: YouTubePlayer
    var isHiddenHost = false

    var body: some View {
        VideoContainer(webView: self.player.webView, isHiddenHost: self.isHiddenHost, epoch: self.player.surfaceEpoch) {
            self.player.surfaceReleased()
        }
        .id(self.player.generation)
    }
}

#if os(iOS)
private typealias ContainerBase = UIView
#else
private typealias ContainerBase = NSView
#endif

private final class VideoContainerView: ContainerBase {
    private let webView: WKWebView
    private let isHiddenHost: Bool
    private let onRelease: () -> Void

    init(webView: WKWebView, isHiddenHost: Bool, onRelease: @escaping () -> Void) {
        self.webView = webView
        self.isHiddenHost = isHiddenHost
        self.onRelease = onRelease
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Takes the web view in, if this container is allowed to have it now.
    func adopt() {
        guard self.window != nil, self.webView.superview !== self else { return }
        // The hidden host only picks up an orphan, or a view left in a container off screen.
        if self.isHiddenHost, self.webView.superview?.window != nil { return }
        self.webView.removeFromSuperview()
        self.webView.frame = self.bounds
        #if os(iOS)
        self.webView.translatesAutoresizingMaskIntoConstraints = true
        self.webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #else
        self.webView.autoresizingMask = [.width, .height]
        #endif
        self.addSubview(self.webView)
    }

    /// Gone from the screen while holding the web view: let another surface take it.
    private func windowChanged() {
        if self.window != nil {
            self.adopt()
        } else if !self.isHiddenHost, self.webView.superview === self {
            self.onRelease()
        }
    }

    func dismantle() {
        guard self.webView.superview === self else { return }
        self.webView.removeFromSuperview()
        if !self.isHiddenHost { self.onRelease() }
    }

    #if os(iOS)
    override func didMoveToWindow() {
        super.didMoveToWindow()
        self.windowChanged()
    }
    #else
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.windowChanged()
    }

    /// Lets every click through to the SwiftUI controls drawn over the video: the page must never
    /// receive one (a click on YouTube's player toggles play / pause).
    override func hitTest(_: NSPoint) -> NSView? { nil }
    #endif
}

#if os(iOS)
private struct VideoContainer: UIViewRepresentable {
    let webView: WKWebView
    let isHiddenHost: Bool
    /// Changes when a visible surface lets go, so the others run `update` and adopt.
    let epoch: Int
    let onRelease: () -> Void

    func makeUIView(context _: Context) -> VideoContainerView {
        let container = VideoContainerView(webView: self.webView, isHiddenHost: self.isHiddenHost, onRelease: self.onRelease)
        container.backgroundColor = .black
        container.clipsToBounds = true
        // The page is only a picture: touches go to the native controls drawn over it.
        container.isUserInteractionEnabled = false
        return container
    }

    func updateUIView(_ container: VideoContainerView, context _: Context) {
        container.adopt()
    }

    static func dismantleUIView(_ container: VideoContainerView, coordinator _: ()) {
        container.dismantle()
    }
}
#else
private struct VideoContainer: NSViewRepresentable {
    let webView: WKWebView
    let isHiddenHost: Bool
    /// Changes when a visible surface lets go, so the others run `update` and adopt.
    let epoch: Int
    let onRelease: () -> Void

    func makeNSView(context _: Context) -> VideoContainerView {
        let container = VideoContainerView(webView: self.webView, isHiddenHost: self.isHiddenHost, onRelease: self.onRelease)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        return container
    }

    func updateNSView(_ container: VideoContainerView, context _: Context) {
        container.adopt()
    }

    static func dismantleNSView(_ container: VideoContainerView, coordinator _: ()) {
        container.dismantle()
    }
}
#endif
