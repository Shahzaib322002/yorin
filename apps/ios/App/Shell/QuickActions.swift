import MangaData
import UIKit

/// The home-screen quick actions (long-press the app icon): Continue reading, Today and
/// Library, all dynamic and handled in the app, so no extension (and no extra App ID) is needed.
/// They are refreshed whenever the app leaves the foreground, so "Continue reading" names the
/// series it will open.
///
/// Builds with optional features add theirs through `register(_:)`: the Friends builds add a
/// Cards action through `SocialFeatures.registerQuickActions()`.
@MainActor
enum QuickActions {
    /// An action a feature adds, shown while `isAvailable` says so.
    struct Extra {
        var type: String
        var title: String
        var systemImage: String
        var isAvailable: @MainActor () -> Bool
        var perform: @MainActor () -> Void
    }

    private(set) static var extras: [Extra] = []

    static func register(_ extra: Extra) {
        extras.removeAll { $0.type == extra.type }
        extras.append(extra)
    }

    /// Rebuilds the icon's actions from the reading history.
    static func refresh() async {
        Social.features?.registerQuickActions()
        var continueTitle: String?
        if let model = AppIntentContext.model {
            continueTitle = await ContinueReading.target(database: model.database)?.title
        }
        UIApplication.shared.shortcutItems = items(continueTitle: continueTitle)
    }

    static func items(continueTitle: String?) -> [UIApplicationShortcutItem] {
        var items = QuickAction.allCases.map { action in
            UIApplicationShortcutItem(
                type: action.rawValue,
                localizedTitle: action.title,
                localizedSubtitle: action == .continueReading ? continueTitle : nil,
                icon: UIApplicationShortcutIcon(systemImageName: action.systemImage)
            )
        }
        for extra in extras where extra.isAvailable() {
            items.append(UIApplicationShortcutItem(
                type: extra.type,
                localizedTitle: extra.title,
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: extra.systemImage)
            ))
        }
        return items
    }

    /// Opens what the action names; false for an action this build doesn't know.
    @discardableResult
    static func perform(_ item: UIApplicationShortcutItem) -> Bool {
        Social.features?.registerQuickActions()
        if let extra = extras.first(where: { $0.type == item.type }) {
            extra.perform()
            return true
        }
        guard let action = QuickAction(rawValue: item.type) else { return false }
        switch action {
        case .continueReading:
            Task { await openContinueReading() }
        case .today:
            DeepLinkCenter.shared.open(.today)
        case .library:
            DeepLinkCenter.shared.open(.library)
        }
        return true
    }

    /// The reader on the chapter to continue, or the library when there is none.
    private static func openContinueReading() async {
        guard let model = AppIntentContext.model,
              let target = await ContinueReading.target(database: model.database)
        else {
            DeepLinkCenter.shared.open(.library)
            return
        }
        DeepLinkCenter.shared.open(.reader(mangaID: target.mangaID, chapterID: target.chapterID))
    }
}

/// The built-in quick actions, in the order the icon's menu lists them.
enum QuickAction: String, CaseIterable {
    case continueReading = "quick-action.continue"
    case today = "quick-action.today"
    case library = "quick-action.library"

    var title: String {
        switch self {
        case .continueReading: "Continue reading"
        case .today: "Today"
        case .library: "Library"
        }
    }

    var systemImage: String {
        switch self {
        case .continueReading: "book"
        case .today: "calendar"
        case .library: "books.vertical"
        }
    }
}

/// Receives quick actions: at launch through the connection options, while running through
/// `windowScene(_:performActionFor:)`. SwiftUI keeps managing the window.
final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_: UIScene, willConnectTo _: UISceneSession, options: UIScene.ConnectionOptions) {
        if let item = options.shortcutItem {
            QuickActions.perform(item)
        }
    }

    func windowScene(
        _: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(QuickActions.perform(shortcutItem))
    }

    func sceneWillResignActive(_: UIScene) {
        Task { await QuickActions.refresh() }
    }
}

extension AppDelegate {
    func application(
        _: UIApplication,
        configurationForConnecting session: UISceneSession,
        options _: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = QuickActionSceneDelegate.self
        return configuration
    }
}
