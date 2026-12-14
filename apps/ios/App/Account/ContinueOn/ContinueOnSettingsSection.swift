import SwiftUI

/// Settings › Account: "Share what I’m playing with my devices" (approved board
/// `docs/design/continue-on/Settings.dc.html`). On by default, per device; off clears this device's row.
struct ContinueOnSettingsSection: View {
    @Bindable var publisher: NowPlayingPublisher
    @Bindable var center: ContinueOnCenter

    private var deviceWord: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    var body: some View {
        Section {
            Toggle("Share what I’m playing with my devices", isOn: $publisher.enabled)
                .accessibilityIdentifier("account.continueOn.share")
        } footer: {
            Text(
                "Your other signed-in devices show “Continue on” with what this \(deviceWord) is watching or reading. "
                    + "Only you can see it, and it’s removed after 30 days. Off: this \(deviceWord) stops sharing "
                    + "and clears what it shared."
            )
        }
        Section {
            Toggle("Show what my other devices are playing", isOn: $center.showEnabled)
                .accessibilityIdentifier("account.continueOn.show")
        } footer: {
            Text("Off hides the Continue on cards and hints on this device.")
        }
    }
}
