import SwiftUI

/// Your player: name, picture, the title under your name, level, tier, achievements, medals,
/// and resetting.
struct FriendsProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var name = ""
    @State private var title: String?
    @State private var jpeg: Data?
    @State private var saving = false
    @State private var confirmingReset = false
    @AppStorage(ArenaAlertSettings.overtakeKey) private var overtakeAlerts = true
    @AppStorage(ArenaAlertSettings.socialKey) private var socialAlerts = true
    private var store: FriendsStore {
        .shared
    }

    var body: some View {
        let profile = store.profile
        let snapshot = store.snapshot
        let held = snapshot.map { $0.titles(heldBy: $0.me).map(\.label) } ?? []
        Form {
            Section {
                VStack(spacing: 10) {
                    AvatarPicker(name: name, currentURL: profile?.avatarURL, jpeg: $jpeg)
                    if let title, !title.isEmpty {
                        TitleChip(title: title)
                    }
                    if let mine = store.arena?.mine {
                        HStack(spacing: 14) {
                            HStack(spacing: 6) {
                                TierBadge(tier: mine.tier, size: 24)
                                Text(mine.tier.name).font(.subheadline.weight(.bold))
                            }
                            Text("Level \(mine.level.level) · \(mine.level.name)").font(.subheadline.weight(.semibold))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                TextField("Name", text: $name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
            } header: {
                Text("Name")
            } footer: {
                Text("1–24 characters.")
            }
            .themedRows()
            Section {
                Picker("Title", selection: $title) {
                    Text("None").tag(String?.none)
                    ForEach(choices(held: held, current: profile?.title), id: \.self) { label in
                        Text(label).tag(String?.some(label))
                    }
                }
            } header: {
                Text("Title under your name")
            } footer: {
                Text(held.isEmpty
                    ? "Earn a title this month (see Titles in the Arena) to show it here."
                    : "Titles you hold this month.")
            }
            .themedRows()
            if let achievements = store.arena?.achievements {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 12) {
                        ForEach(achievements.filter(\.unlocked)) { AchievementBadge(progress: $0, size: 44) }
                    }
                    .padding(.vertical, 6)
                } header: {
                    Text("Achievements · \(achievements.count(where: \.unlocked))/\(achievements.count)")
                } footer: {
                    if !achievements.contains(where: \.unlocked) {
                        Text("Read your first chapter to unlock one.")
                    }
                }
                .themedRows()
            }
            if let snapshot {
                Section {
                    MedalShelf(
                        name: name.isEmpty ? "You" : name,
                        avatarURL: profile?.avatarURL,
                        color: palette.primary,
                        medals: snapshot.medals(of: snapshot.me)
                    )
                    .padding(.vertical, 4)
                } header: {
                    Text("Your medals")
                }
                .themedRows()
            }
            Section {
                Toggle("Overtake alerts", isOn: $overtakeAlerts)
                Toggle("Reaction & comment alerts", isOn: $socialAlerts)
            } header: {
                Text("Arena alerts")
            } footer: {
                Text("Notifications on this device when a friend passes you (today, a challenge or the "
                    + "season) or reacts to and comments on your reads. Checked when the app opens and "
                    + "in background refresh.")
            }
            .themedRows()
            .onChange(of: overtakeAlerts || socialAlerts) { _, on in
                if on {
                    Task { await LibraryUpdater.requestNotificationPermission() }
                }
            }
            Section {
                Button("Reset player", role: .destructive) { confirmingReset = true }
            } footer: {
                Text("Signs this device out of the Arena. You'll start over at 0 as a new player; "
                    + "your old player and its history stay with your friends.")
            }
            .themedRows()
        }
        .themedBackground()
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView()
                } else {
                    Button("Save") { save() }
                        .disabled(FriendsProfile.validName(name) == nil)
                }
            }
        }
        .confirmationDialog("Reset player?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset player", role: .destructive) {
                Task {
                    await store.resetPlayer()
                    dismiss()
                }
            }
        } message: {
            Text("You'll leave the Arena on this device and register again as someone new.")
        }
        .onAppear {
            name = profile?.displayName ?? ""
            title = profile?.title
        }
    }

    /// Held titles, plus the current one so the picker can show it even after losing it.
    private func choices(held: [String], current: String?) -> [String] {
        var result = held
        if let current, !current.isEmpty, !result.contains(current) {
            result.append(current)
        }
        return result
    }

    private func save() {
        saving = true
        Task {
            let saved = await store.updateProfile(name: name, title: title, avatarJPEG: jpeg)
            saving = false
            if saved {
                dismiss()
            }
        }
    }
}
