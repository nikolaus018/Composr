import AppKit
import SwiftUI
import WebKit
import ComposrReference

/// Signing in to YouTube, so songs can be fetched. You type into Google's own page; Composr never sees a password.
@MainActor @Observable final class YouTube {
    static let shared = YouTube()
    private(set) var signedIn = Login.signedIn
    /// A song is waiting for this. Shown in the chat until you've signed in or gone on without.
    var wanted = false
    var problem: String?
    private(set) var working = false
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var watching: NSObjectProtocol?
    @ObservationIgnored private var after: (() -> Void)?

    /// `then` runs once you're signed in.
    func signIn(then: (() -> Void)? = nil) {
        after = then ?? after; problem = nil; if let w = window { w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 680), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Sign In to YouTube"; w.isReleasedWhenClosed = false; w.minSize = NSSize(width: 420, height: 520); w.contentView = NSHostingView(rootView: SignInPage()); w.center(); window = w
        watching = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let o = self?.watching { NotificationCenter.default.removeObserver(o); self?.watching = nil }; self?.window = nil; self?.after = nil } }
        w.makeKeyAndOrderFront(nil); NSApp.activate()
    }
    func signOut() { Login.keep(nil); signedIn = false }
    func done(_ cookies: [HTTPCookie]) {
        guard window != nil, let t = Login.write(cookies) else { return }; guard Login.keep(t) else { problem = Login.SignIn.locked.errorDescription; return }; finish()
    }
    func borrow(_ browser: String) {
        guard !working else { return }; working = true; problem = nil
        Task { let e = await Task.detached { () -> String? in do { try Login.borrow(from: browser); return nil } catch { return error.localizedDescription } }.value; working = false; if let e { problem = e } else { finish() } }
    }
    private func finish() { signedIn = true; wanted = false; problem = nil; let f = after; after = nil; window?.close(); f?() }
    /// A song couldn't be fetched because YouTube wants to know who's asking.
    func refused(_ r: Refused) { if r.wantsLogin { wanted = true; if r.expired { Login.keep(nil); signedIn = false } } }
}

private struct SignInPage: View {
    @State private var host = ""
    var body: some View {
        let y = YouTube.shared
        VStack(spacing: 0) {
            HStack(spacing: 6) { Image(systemName: "lock.fill").imageScale(.small); Text(host.isEmpty ? "Loading…" : host) }.font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 8).help("The site this page comes from")
            Divider(); Page(host: $host); Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Composr uses this only to fetch songs you ask for. The sign-in stays in your keychain. YouTube can restrict accounts used for downloading, so a second account is the safer choice.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let p = y.problem { Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.primary, .yellow).fixedSize(horizontal: false, vertical: true) }
                if !Login.browsers.isEmpty { HStack { Menu("Use the Sign-In from a Browser") { ForEach(Login.browsers, id: \.id) { b in Button(b.name) { y.borrow(b.id) } } }.fixedSize().disabled(y.working).help("If Google won't let you sign in here. macOS may ask for permission to read that browser's cookies."); if y.working { ProgressView().controlSize(.small) } } }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
    }
    /// Google's page, forgotten when the window closes. YouTube replaces the sign-in of a page that stays open.
    private struct Page: NSViewRepresentable {
        @Binding var host: String
        func makeCoordinator() -> Watch { Watch { h in host = h } }
        func makeNSView(context: Context) -> WKWebView {
            let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); c.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
            let v = WKWebView(frame: .zero, configuration: c); v.navigationDelegate = context.coordinator; v.uiDelegate = context.coordinator; v.allowsBackForwardNavigationGestures = true
            v.load(URLRequest(url: URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fwww.youtube.com%2Fsignin%3Faction_handle_signin%3Dtrue%26app%3Ddesktop%26next%3D%252F")!)); return v
        }
        func updateNSView(_ v: WKWebView, context: Context) {}
    }
    private final class Watch: NSObject, WKNavigationDelegate, WKUIDelegate {
        let at: (String) -> Void; init(_ at: @escaping (String) -> Void) { self.at = at }
        func webView(_ v: WKWebView, didCommit n: WKNavigation!) { at(v.url?.host ?? "") }
        func webView(_ v: WKWebView, didFinish n: WKNavigation!) {
            guard let u = v.url, let h = u.host, h == "youtube.com" || h.hasSuffix(".youtube.com"), h != "consent.youtube.com", !u.path.hasPrefix("/signin") else { return }
            v.configuration.websiteDataStore.httpCookieStore.getAllCookies { c in MainActor.assumeIsolated { YouTube.shared.done(c) } }
        }
        func webView(_ v: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { if (e as NSError).code != NSURLErrorCancelled { YouTube.shared.problem = "The page couldn't be opened. \(e.localizedDescription)" } }
        /// Links that want a window of their own open in this one.
        func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { if a.targetFrame == nil { v.load(a.request) }; return nil }
    }
}
/// Shown wherever a song couldn't be had without signing in.
struct SignInToYouTube: View {
    var then: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("YouTube wants you to sign in", systemImage: "person.crop.circle.badge.questionmark").font(.callout.weight(.semibold)); Text("Sign in once, and Composr can fetch this song and others you ask for.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Button("Not Now") { YouTube.shared.wanted = false }; Spacer(); Button("Sign In…") { YouTube.shared.signIn(then: then) }.buttonStyle(.borderedProminent) }.controlSize(.small)
        }.padding(12).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) }
    }
}
