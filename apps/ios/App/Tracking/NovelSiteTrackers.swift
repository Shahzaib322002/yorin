import Foundation
import NovelCore
import Observation
import SwiftUI
import WebKit

/// The session secret of a site that logs in on a web page (Novel Updates: the site's cookies; NovelList: the JWT of
/// its session cookie): in the Keychain on this device only, never in a backup and never logged.
final class NovelSiteSecretStore: NovelWebSession, @unchecked Sendable {
    private let key: String

    init(trackerID: Int) {
        key = "tracker.novelsite.\(trackerID).secret"
    }

    var isLoggedIn: Bool {
        secret() != nil
    }

    func secret() -> String? {
        Keychain.get(key).flatMap { $0.isEmpty ? nil : $0 }
    }

    func save(_ secret: String) {
        Keychain.set(secret, for: key, thisDeviceOnly: true)
    }

    func clear() {
        Keychain.set(nil, for: key)
    }
}

/// The uuids behind NovelList's numeric remote ids (nothing secret).
final class NovelListIDStore: NovelListIDs, @unchecked Sendable {
    private let defaults: UserDefaults
    private static let key = "novellist_ids"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func uuid(forRemoteID id: Int64) -> String? {
        (defaults.dictionary(forKey: Self.key) as? [String: String])?[String(id)]
    }

    func remember(_ uuid: String, forRemoteID id: Int64) {
        var all = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        guard all[String(id)] != uuid else { return }
        all[String(id)] = uuid
        defaults.set(all, forKey: Self.key)
    }
}

/// One site's login as the settings rows show it.
@MainActor
@Observable
final class NovelSiteAccount {
    let tracker: TrackerID
    private(set) var isLoggedIn: Bool
    @ObservationIgnored let store: NovelSiteSecretStore

    init(tracker: TrackerID) {
        self.tracker = tracker
        store = NovelSiteSecretStore(trackerID: tracker.rawValue)
        isLoggedIn = store.isLoggedIn
    }

    var loginURL: URL? {
        URL(string: tracker == .novelUpdates ? NovelUpdatesPages.loginURL : NovelListPages.loginURL)
    }

    /// The site's host, for the cookies of its web view session.
    var host: String {
        tracker == .novelUpdates ? "novelupdates.com" : "novellist.co"
    }

    var userAgent: String? {
        tracker == .novelUpdates ? NovelUpdatesPages.userAgent : nil
    }

    func save(_ secret: String) {
        store.save(secret)
        isLoggedIn = true
    }

    func logOut() async {
        store.clear()
        isLoggedIn = false
        await Self.clearCookies(host: host)
    }

    /// Forgets the site's cookies in the web view before a login page opens, so an old session isn't taken again.
    func clearWebSession() async {
        await Self.clearCookies(host: host)
    }

    /// The Cookie header the web view holds for the site.
    func cookieHeader() async -> String? {
        let cookies = await Self.cookies(host: host)
        return cookies.isEmpty ? nil : cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    /// Keeps the session when the site's cookie is in the web view; true once it is.
    func acceptSession() async -> Bool {
        let header = await cookieHeader()
        switch tracker {
        case .novelUpdates:
            guard NovelUpdatesPages.isLoggedInCookie(header), let header else { return false }
            save(header)
            return true
        default:
            guard let token = NovelListAuth.tokenFromCookies(header) else { return false }
            save(token)
            return true
        }
    }

    private static func cookies(host: String) async -> [HTTPCookie] {
        await WKWebsiteDataStore.default().httpCookieStore.allCookies().filter {
            let domain = $0.domain.hasPrefix(".") ? String($0.domain.dropFirst()) : $0.domain
            return domain == host || domain.hasSuffix("." + host)
        }
    }

    /// Forgets the site's cookies in the web view, so the next login starts clean.
    private static func clearCookies(host: String) async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in await cookies(host: host) {
            await store.deleteCookie(cookie)
        }
    }
}

/// Novel Updates and NovelList as the app holds them: the logins and the apis on them.
@MainActor
@Observable
final class NovelSiteTrackers {
    let novelUpdatesAccount = NovelSiteAccount(tracker: .novelUpdates)
    let novelListAccount = NovelSiteAccount(tracker: .novelList)
    @ObservationIgnored private(set) lazy var novelUpdates = NovelUpdatesAPI(
        session: novelUpdatesAccount.store, transport: Self.live
    )
    @ObservationIgnored private(set) lazy var novelList: NovelListAPI = {
        let account = novelListAccount
        return NovelListAPI(
            session: account.store, transport: Self.live, ids: NovelListIDStore(),
            cookies: { await account.cookieHeader() }
        )
    }()

    func account(_ tracker: TrackerID) -> NovelSiteAccount? {
        switch tracker {
        case .novelUpdates: novelUpdatesAccount
        case .novelList: novelListAccount
        default: nil
        }
    }

    func isLoggedIn(_ tracker: TrackerID) -> Bool {
        account(tracker)?.isLoggedIn ?? false
    }

    /// One request, with no cookie storage (the login's own cookie or token is sent by hand), short timeouts and an
    /// answer capped at 4 MB so a wrong page can't fill memory.
    static let live: NovelWebTransport = { request in
        let (data, response) = try await session.data(for: request)
        // swiftlint:disable:next optional_data_string_conversion
        let text = String(decoding: Array(data.prefix(4 * 1024 * 1024)), as: UTF8.self)
        return NovelWebReply(code: (response as? HTTPURLResponse)?.statusCode ?? 0, body: text)
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()
}

// MARK: Login

/// The site's own login page in a web view. The user logs in on the site; this only reads the session cookie the site
/// sets (never the password) and closes once it is there.
struct NovelSiteLoginSheet: View {
    let account: NovelSiteAccount
    var onLoggedIn: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    /// The old cookies are gone and the page may load.
    @State private var cleared = false
    /// A page finished loading in this sheet: only then can a cookie be a new session.
    @State private var pageLoaded = false

    var body: some View {
        NavigationStack {
            Group {
                if let url = account.loginURL {
                    if cleared {
                        NovelSiteWebView(url: url, userAgent: account.userAgent) { pageLoaded = true }
                            .ignoresSafeArea(edges: .bottom)
                    } else {
                        ProgressView()
                    }
                } else {
                    Text("This page can't be opened.")
                }
            }
            .navigationTitle(account.tracker.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                // A session left from before (an expired login) must not be accepted again
                await account.clearWebSession()
                cleared = true
                // The cookie shows up some time after the page that sets it has loaded
                while !Task.isCancelled {
                    if pageLoaded, await account.acceptSession() {
                        Haptics.play(.success)
                        onLoggedIn()
                        dismiss()
                        return
                    }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }
        }
    }
}

private struct NovelSiteWebView: UIViewRepresentable {
    let url: URL
    let userAgent: String?
    let onPageLoaded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPageLoaded)
    }

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.navigationDelegate = context.coordinator
        if let userAgent {
            view.customUserAgent = userAgent
        }
        view.load(URLRequest(url: url))
        return view
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onPageLoaded: () -> Void

        init(_ onPageLoaded: @escaping () -> Void) {
            self.onPageLoaded = onPageLoaded
        }

        func webView(_: WKWebView, didFinish _: WKNavigation!) {
            onPageLoaded()
        }
    }

    func updateUIView(_: WKWebView, context _: Context) {}
}

/// Settings › Tracking › Novel sites: Novel Updates and NovelList, logged in through the site's own page. Shown only
/// when Books and novels are on.
struct NovelSiteTrackingSection: View {
    @Environment(AppModel.self) private var app
    @State private var loggingIn: TrackerID?
    @State private var confirmingLogOut: TrackerID?

    private var sites: NovelSiteTrackers {
        app.tracking.novelSites
    }

    var body: some View {
        Section {
            ForEach(TrackerID.novelSiteTrackers) { tracker in
                if let account = sites.account(tracker) {
                    row(tracker, account)
                }
            }
        } header: {
            Text("Novel sites")
        } footer: {
            Text("Novel Updates and NovelList have no app login: you log in on the site's own page, and only its "
                + "session stays in the Keychain on this device. Chapters you read are sent one request at a time.")
        }
        .themedRows()
        .sheet(item: $loggingIn) { tracker in
            if let account = sites.account(tracker) {
                NovelSiteLoginSheet(account: account) { app.tracking.clearExpiredLogin(tracker) }
            }
        }
        .confirmationDialog(
            "Log out of \(confirmingLogOut?.name ?? "")?",
            isPresented: Binding(get: { confirmingLogOut != nil }, set: {
                if !$0 {
                    confirmingLogOut = nil
                }
            }),
            titleVisibility: .visible
        ) {
            Button("Log out", role: .destructive) {
                if let tracker = confirmingLogOut, let account = sites.account(tracker) {
                    Task { await account.logOut() }
                }
            }
        } message: {
            Text("Linked novels stay linked here, but stop syncing until you log in again.")
        }
    }

    private func row(_ tracker: TrackerID, _ account: NovelSiteAccount) -> some View {
        HStack(spacing: 14) {
            TrackerLogo(tracker: tracker, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(tracker.name).font(.body.weight(.semibold))
                if account.isLoggedIn {
                    Text("Logged in").font(.caption).foregroundStyle(.secondary)
                } else if app.tracking.expiredLogins.contains(tracker) {
                    Label("Login expired · log in again", systemImage: "exclamationmark.circle.fill")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    Text("Not logged in").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if account.isLoggedIn {
                Button("Log out", role: .destructive) { confirmingLogOut = tracker }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
            } else {
                Button("Log in") { loggingIn = tracker }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("novelsite-row-\(tracker.rawValue)")
    }
}
