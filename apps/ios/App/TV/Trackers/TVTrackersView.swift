import MangaData
import SwiftUI

/// Settings › Trackers: AniList, MyAnimeList and Kitsu for anime, Trakt and Simkl for movies and shows. Simkl signs
/// in with a code; the others use the login Receive from iPhone brings (their browser sign-in needs a WebView, which
/// tvOS doesn't have, and Trakt's device code needs a client secret the apps don't ship).
struct TVTrackersView: View {
    @Environment(TVModel.self) private var model
    @Environment(\.tvOpenSetup) private var open
    @State private var confirming: TrackerID?
    @State private var needsPhone: TrackerID?

    private static let trackers: [TrackerID] = [.aniList, .myAnimeList, .kitsu, .trakt, .simkl]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.space3) {
                TVHeader(
                    title: "Trackers",
                    subtitle: "Watched episodes update your lists, and movies and shows scrobble as you watch."
                )
                VStack(spacing: TVTheme.space2) {
                    ForEach(Self.trackers) { tracker in
                        row(tracker)
                    }
                    updateRow
                }
                .focusSection()
                Text("AniList, MyAnimeList and Kitsu update anime. Trakt and Simkl follow movies and shows.")
                    .font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary)
            }
            .padding(.leading, TVTheme.contentInset)
            .padding(.trailing, TVTheme.safeSide)
            .padding(.vertical, TVTheme.safeVertical)
            .frame(maxWidth: 1500, alignment: .leading)
        }
        .confirmationDialog(
            "Sign out of \(confirming?.name ?? "")?",
            isPresented: Binding(get: { confirming != nil }, set: {
                if !$0 {
                    confirming = nil
                }
            }),
            titleVisibility: .visible
        ) {
            Button("Sign out", role: .destructive) {
                if let tracker = confirming {
                    model.tracking.logOut(tracker)
                    model.trackerLoggedIn(tracker)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(
            needsPhone.map { "Sign in to \($0.name)" } ?? "",
            isPresented: Binding(get: { needsPhone != nil }, set: {
                if !$0 {
                    needsPhone = nil
                }
            })
        ) {
            if needsPhone != .myAnimeList {
                Button("Receive from iPhone") { open(.receive) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(needsPhone == .myAnimeList
                ? "MyAnimeList can't sign in on Apple TV yet. AniList and Kitsu update anime too."
                : "Sign in on your iPhone (Settings › Tracking), then send it here from Settings › Send to TV.")
        }
    }

    private func status(_ tracker: TrackerID) -> String {
        _ = model.loginRevision
        guard model.tracking.isLoggedIn(tracker) else {
            return model.tracking.expiredLogins.contains(tracker) ? "Signed out. Sign in again" : "Not signed in"
        }
        let name: String? = switch tracker {
        case .myAnimeList: model.tracking.malUserName
        case .kitsu: model.tracking.kitsuUserName
        case .trakt, .simkl: model.tracking.tv.username(tracker)
        default: nil
        }
        return name.map { "Signed in as \($0)" } ?? "Signed in"
    }

    private func row(_ tracker: TrackerID) -> some View {
        let signedIn = { _ = model.loginRevision; return model.tracking.isLoggedIn(tracker) }()
        return Button {
            if signedIn {
                confirming = tracker
            } else if tracker == .simkl {
                open(.simkl)
            } else {
                needsPhone = tracker
            }
        } label: {
            HStack(spacing: TVTheme.space3) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tracker.name).font(TVTheme.Fonts.bodyMedium).lineLimit(1)
                    Text(status(tracker)).font(TVTheme.Fonts.caption).opacity(0.7).lineLimit(1)
                }
                Spacer(minLength: TVTheme.space3)
                Text(signedIn ? "Sign out" : (tracker == .simkl ? "Sign in" : "Use iPhone"))
                    .font(TVTheme.Fonts.bodyMedium)
                    .opacity(0.8)
            }
            .padding(.horizontal, TVTheme.space3)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        }
        .buttonStyle(TVListRowStyle())
        .tvFocusable("tracker.\(tracker.rawValue)")
    }

    private var updateRow: some View {
        let always = model.mediaTracking.updateMode != .never
        return Button {
            model.mediaTracking.updateMode = always ? .never : .always
            model.trackerLoggedIn(.aniList)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Update trackers after watching").font(TVTheme.Fonts.bodyMedium)
                    Text("Sends each finished episode and scrobbles movies and shows.")
                        .font(TVTheme.Fonts.caption).opacity(0.7)
                }
                Spacer(minLength: TVTheme.space3)
                Text(always ? "On" : "Off").font(TVTheme.Fonts.bodyMedium)
            }
            .padding(.horizontal, TVTheme.space3)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        }
        .buttonStyle(TVListRowStyle())
        .tvFocusable("tracker.update")
        .accessibilityValue(always ? "On" : "Off")
    }
}
