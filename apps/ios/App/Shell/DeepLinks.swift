import Foundation
import Observation
import SwiftUI
import UserNotifications

/// A screen that notifications and Siri open, written into a notification's `userInfo` as text.
enum AppLink: Hashable, Sendable {
    case sourceHealth
    /// Recents, showing updates.
    case updates
    case recaps
    /// Today's finished chapters.
    case today
    /// The Library tab, at its top.
    case library
    /// A page of the social features (Friends builds), by name; see `SocialFeatures.linkDestination`.
    case social(String)
    case manga(Int64)
    case reader(mangaID: Int64, chapterID: Int64)
    /// A Movies & TV title, from a widget's Continue Watching row (`yorin://media/<id>`, looked up in the
    /// database by `MediaLinks`). No `rawValue` round-trip: the id alone can't rebuild the target.
    case mediaDetail(MediaTarget)

    static let userInfoKey = "appLink"

    var rawValue: String {
        switch self {
        case .sourceHealth: "source-health"
        case .updates: "updates"
        case .recaps: "recaps"
        case .today: "today"
        case .library: "library"
        case let .social(name): name
        case let .manga(id): "manga/\(id)"
        case let .reader(mangaID, chapterID): "reader/\(mangaID)/\(chapterID)"
        case .mediaDetail: "media-detail"
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    init?(rawValue: String) {
        let parts = rawValue.split(separator: "/").map(String.init)
        switch parts.first {
        case "source-health": self = .sourceHealth
        case "updates": self = .updates
        case "recaps": self = .recaps
        case "today": self = .today
        case "library": self = .library
        case "manga":
            guard parts.count == 2, let id = Int64(parts[1]) else { return nil }
            self = .manga(id)
        case "reader":
            guard parts.count == 3, let manga = Int64(parts[1]), let chapter = Int64(parts[2]) else { return nil }
            self = .reader(mangaID: manga, chapterID: chapter)
        default:
            guard Social.features?.linkDestination(rawValue) != nil else { return nil }
            self = .social(rawValue)
        }
    }

    /// The tab it opens on and the pages pushed there.
    var destination: (tab: RootView.Tab, path: [Route]) {
        switch self {
        case .sourceHealth: (.browse, [.sourceHealth])
        case .updates: (.recents, [])
        case .recaps: (.recents, [.recaps])
        case .today: (.recents, [.readingDay(Calendar.current.startOfDay(for: .now))])
        case .library: (.library, [])
        case let .social(name): Social.features?.linkDestination(name) ?? (.library, [])
        case let .manga(id): (.library, [.manga(id: id)])
        // Back from the reader lands on the manga, as when reading from its page.
        case let .reader(mangaID, chapterID):
            (.library, [.manga(id: mangaID), .reader(mangaID: mangaID, chapterID: chapterID)])
        case let .mediaDetail(target): (.library, [.mediaDetail(target)])
        }
    }
}

/// Links waiting to be opened by the shell: from a tapped notification or an App Intent, which
/// may arrive before the first screen is up.
@MainActor
@Observable
final class DeepLinkCenter {
    static let shared = DeepLinkCenter()

    struct Request: Equatable {
        let id = UUID()
        let link: AppLink
    }

    private(set) var request: Request?

    func open(_ link: AppLink) {
        request = Request(link: link)
    }

    func consume() {
        request = nil
    }
}

extension View {
    /// Opens what `DeepLinkCenter` asks for on the shared tab paths.
    func deepLinkNavigation(
        selection: Binding<RootView.Tab>,
        paths: Binding<[RootView.Tab: NavigationPath]>
    ) -> some View {
        modifier(DeepLinkNavigation(selection: selection, paths: paths))
    }
}

private struct DeepLinkNavigation: ViewModifier {
    @Binding var selection: RootView.Tab
    @Binding var paths: [RootView.Tab: NavigationPath]

    func body(content: Content) -> some View {
        content
            .onChange(of: DeepLinkCenter.shared.request, initial: true) { _, request in
                guard let request else { return }
                DeepLinkCenter.shared.consume()
                let destination = request.link.destination
                if request.link == .updates {
                    UserDefaults.standard.set(RecentsViewType.updates.rawValue, forKey: "recents_view_type")
                }
                selection = destination.tab
                var path = NavigationPath()
                for route in destination.path {
                    path.append(route)
                }
                paths[destination.tab] = path
            }
    }
}

/// Tapped notifications open their link; notifications also show while the app is open.
extension AppDelegate: UNUserNotificationCenterDelegate {
    func application(
        _: UIApplication,
        didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let text = response.notification.request.content.userInfo[AppLink.userInfoKey] as? String
        guard let link = text.flatMap(AppLink.init(rawValue:)) else { return }
        await MainActor.run { DeepLinkCenter.shared.open(link) }
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let request = notification.request
        // Social alerts only matter when the app is closed; social screens show the same news.
        // Library updates and source health keep their banners.
        if Social.features?.silencesNotification(
            identifier: request.identifier,
            userInfo: request.content.userInfo
        ) == true {
            return []
        }
        return [.banner, .list, .sound]
    }
}

extension View {
    /// Opens `yorin://media/<id>` links (a widget's Continue Watching row) on the title's detail page.
    /// Unknown ids and other `yorin://` links are ignored here (`accountLinks` handles the sign-in ones).
    func mediaLinks() -> some View {
        modifier(MediaLinks())
    }
}

private struct MediaLinks: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.onOpenURL { url in
            guard url.scheme == "yorin", url.host() == "media",
                  let id = Int64(url.pathComponents.dropFirst().first ?? "") else { return }
            Task {
                do {
                    guard let record = try await app.database.media(id: id) else { return }
                    let target = MediaTarget(
                        sourceID: record.sourceID,
                        url: record.url,
                        title: record.title,
                        coverURL: record.thumbnailURL,
                        kind: record.kind
                    )
                    DeepLinkCenter.shared.open(.mediaDetail(target))
                } catch {
                    return
                }
            }
        }
    }
}
