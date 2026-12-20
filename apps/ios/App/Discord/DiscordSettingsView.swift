import SwiftUI

/// Settings > Discord (`docs/discord-presence.md`, boards dp-iPhoneSettings): link a Discord account, then show what
/// you watch or read on your profile. Off by default; nothing leaves the device until it is on and Discord is linked.
struct DiscordSettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var discord = app.discord
        List {
            accountSection(discord)
            if discord.link != .unavailable {
                Section {
                    Toggle("Show on Discord", isOn: $discord.enabled)
                        .disabled(!discord.isLinked)
                } footer: {
                    Text(discord.isLinked
                        ? "Shows what you watch or read in Yorin on your Discord profile. Incognito and Friends never show."
                        : "Connect Discord first.")
                }
                .themedRows()
                Section {
                    Toggle("Show titles", isOn: $discord.showTitles)
                    Toggle("Show covers", isOn: $discord.showCovers)
                        .disabled(!discord.showTitles)
                    Toggle("View on AniList button", isOn: $discord.anilistButton)
                        .disabled(!discord.showTitles)
                    Toggle("Hide 18+ titles", isOn: $discord.hideAdult)
                } header: {
                    Text("Privacy")
                } footer: {
                    Text(
                        "With titles off, Discord only says \"Watching anime\" or \"Reading manga\". The source, add-on, server or file name is never shared."
                    )
                }
                .themedRows()
                .disabled(!discord.enabled)
                Section {
                    Toggle("Anime and video", isOn: $discord.shareVideo)
                    Toggle("Manga", isOn: $discord.shareManga)
                    Toggle("Books", isOn: $discord.shareBooks)
                } header: {
                    Text("Share")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Reading stops showing when you leave Yorin. Paused video clears after 10 minutes.")
                        FeatureCredit(feature: "discord-presence")
                    }
                }
                .themedRows()
                .disabled(!discord.enabled)
            }
        }
        .navigationTitle("Discord")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }

    private func accountSection(_ discord: DiscordPresenceCenter) -> some View {
        Section {
            switch discord.link {
            case .unavailable:
                Label("Not in this build", systemImage: "nosign")
                    .foregroundStyle(.secondary)
            case .signedOut:
                Button("Connect Discord") { Task { await discord.connectAccount() } }
            case .connecting:
                HStack {
                    Text("Connecting to Discord")
                    Spacer()
                    ProgressView()
                }
            case let .linked(name):
                Label(name.map { "Connected as \($0)" } ?? "Connected to Discord", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Button("Disconnect", role: .destructive) { discord.disconnectAccount() }
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                Button("Connect Discord") { Task { await discord.connectAccount() } }
            }
        } header: {
            Text("Account")
        } footer: {
            if discord.link == .unavailable {
                Text("This build of Yorin was made without the Discord Social SDK, so Discord status is off.")
            } else if !discord.isLinked {
                Text("Signing in opens Discord in a browser sheet. Yorin only asks to set your activity.")
            }
        }
        .themedRows()
    }
}
