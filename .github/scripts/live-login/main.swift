import AppKit
import SwiftUI
import WebKit

// One-time sign-in for the live checks' test account: shows the app's own Google sign-in page in a
// throwaway data store, then prints the session (base64) on stdout for `live-login.sh`.
// Nothing is written to disk and the password is only typed into Google's page.

/// What `LoginView` needs from the app's player.
enum WebPlayer {
    static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
}

@MainActor
final class LoginApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let store = WKWebsiteDataStore.nonPersistent()
    private var window: NSWindow?
    private var finishing = false

    func applicationDidFinishLaunching(_: Notification) {
        let login = LoginView(dataStore: self.store) { [weak self] in self?.reachedMusic() }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 720),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        window.title = "Spool live checks: sign in with the TEST account"
        window.contentView = NSHostingView(rootView: login)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        NSApp.activate()
    }

    func windowWillClose(_: Notification) {
        if !self.finishing { exit(1) }
    }

    private func reachedMusic() {
        guard !self.finishing else { return }
        Task {
            // The last cookies arrive just after the page.
            try? await Task.sleep(for: .seconds(4))
            guard !self.finishing,
                  let data = AuthCookies.archive(await self.store.httpCookieStore.allCookies())
            else { return }
            self.finishing = true
            FileHandle.standardOutput.write(Data(data.base64EncodedString().utf8))
            exit(0)
        }
    }
}

let delegate = LoginApp()
NSApplication.shared.setActivationPolicy(.regular)
// Without an Edit menu, pasting into the sign-in page does not work.
let edit = NSMenu(title: "Edit")
edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
let editItem = NSMenuItem()
editItem.submenu = edit
let menu = NSMenu()
menu.addItem(NSMenuItem())
menu.addItem(editItem)
NSApplication.shared.mainMenu = menu
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
