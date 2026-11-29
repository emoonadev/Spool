import SwiftUI
import WebKit

/// Shows the video player's web view. One web view can only live in one place, so each surface
/// is a container that takes the web view in:
/// - a visible surface (the watch screen) always takes it;
/// - the hidden host in `RootView` only takes it back when no other surface holds it, so a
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

/// Whether a container may take the web view now.
@MainActor
private func shouldAdopt(_ webView: WKWebView, into container: AnyObject, isHiddenHost: Bool, hasWindow: Bool) -> Bool {
    guard webView.superview !== container else { return false }
    if !isHiddenHost { return true }
    // The hidden host only picks up an orphan (or a view left in a container off screen).
    return webView.superview == nil || !hasWindow
}

#if os(iOS)
private struct VideoContainer: UIViewRepresentable {
    let webView: WKWebView
    let isHiddenHost: Bool
    /// Changes when a visible surface lets go, so the hidden host runs `update` and adopts.
    let epoch: Int
    let onRelease: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onRelease: self.onRelease, isHiddenHost: self.isHiddenHost) }

    func makeUIView(context _: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        container.clipsToBounds = true
        // The page is only a picture: touches go to the native controls drawn over it.
        container.isUserInteractionEnabled = false
        self.adopt(into: container)
        return container
    }

    func updateUIView(_ container: UIView, context _: Context) {
        self.adopt(into: container)
    }

    static func dismantleUIView(_ container: UIView, coordinator: Coordinator) {
        let held = container.subviews.contains { $0 is WKWebView }
        for subview in container.subviews where subview is WKWebView { subview.removeFromSuperview() }
        if held, !coordinator.isHiddenHost { coordinator.onRelease() }
    }

    private func adopt(into container: UIView) {
        guard shouldAdopt(self.webView, into: container, isHiddenHost: self.isHiddenHost,
                          hasWindow: self.webView.window != nil) else { return }
        self.webView.removeFromSuperview()
        self.webView.translatesAutoresizingMaskIntoConstraints = true
        self.webView.frame = container.bounds
        self.webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(self.webView)
    }

    final class Coordinator {
        let onRelease: () -> Void
        let isHiddenHost: Bool
        init(onRelease: @escaping () -> Void, isHiddenHost: Bool) {
            self.onRelease = onRelease
            self.isHiddenHost = isHiddenHost
        }
    }
}
#else
private struct VideoContainer: NSViewRepresentable {
    let webView: WKWebView
    let isHiddenHost: Bool
    let epoch: Int
    let onRelease: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onRelease: self.onRelease, isHiddenHost: self.isHiddenHost) }

    func makeNSView(context _: Context) -> NSView {
        let container = PassthroughView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        self.adopt(into: container)
        return container
    }

    func updateNSView(_ container: NSView, context _: Context) {
        self.adopt(into: container)
    }

    static func dismantleNSView(_ container: NSView, coordinator: Coordinator) {
        let held = container.subviews.contains { $0 is WKWebView }
        for subview in container.subviews where subview is WKWebView { subview.removeFromSuperview() }
        if held, !coordinator.isHiddenHost { coordinator.onRelease() }
    }

    private func adopt(into container: NSView) {
        guard shouldAdopt(self.webView, into: container, isHiddenHost: self.isHiddenHost,
                          hasWindow: self.webView.window != nil) else { return }
        self.webView.removeFromSuperview()
        self.webView.frame = container.bounds
        self.webView.autoresizingMask = [.width, .height]
        container.addSubview(self.webView)
    }

    final class Coordinator {
        let onRelease: () -> Void
        let isHiddenHost: Bool
        init(onRelease: @escaping () -> Void, isHiddenHost: Bool) {
            self.onRelease = onRelease
            self.isHiddenHost = isHiddenHost
        }
    }
}

/// Lets every click through to the SwiftUI controls drawn over the video: the page must never
/// receive one (a click on YouTube's player toggles play / pause).
private final class PassthroughView: NSView {
    override func hitTest(_: NSPoint) -> NSView? { nil }
}
#endif
