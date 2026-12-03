import Foundation

@MainActor
extension QuickActions {
    /// Friends build: a "Shiori Cards" action while the Friends feature is set up.
    static func registerFriendsActions() {
        register(Extra(
            type: "quick-action.cards",
            title: "Shiori Cards",
            systemImage: "rectangle.stack.fill",
            isAvailable: { FriendsStore.shared.isConfigured },
            perform: { DeepLinkCenter.shared.open(.social(FriendsSocialFeatures.cardsHubLink)) }
        ))
    }
}
