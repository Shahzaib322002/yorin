import PhotosUI
import SwiftUI

/// Shown when the build has no Supabase URL or key.
struct LeagueNotConfiguredView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Arena not configured", systemImage: "trophy")
        } description: {
            Text("This build doesn't know where the Reading Arena lives yet. "
                + "Add the project URL and key to Config/Friends.xcconfig and rebuild.")
        }
    }
}

/// A picked photo for an avatar, made square and small, with the picker button around it.
struct AvatarPicker: View {
    let name: String
    let currentURL: String?
    @Binding var jpeg: Data?

    @Environment(\.palette) private var palette
    @State private var item: PhotosPickerItem?

    var body: some View {
        PhotosPicker(selection: $item, matching: .images) {
            ZStack(alignment: .bottomTrailing) {
                if let jpeg, let image = UIImage(data: jpeg) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 96, height: 96).clipShape(Circle())
                } else {
                    FriendsAvatar(name: name.isEmpty ? "?" : name, url: currentURL, size: 96, color: palette.primary)
                }
                Image(systemName: "camera.fill")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(palette.onPrimary)
                    .padding(7)
                    .background(palette.primary, in: Circle())
                    .overlay(Circle().strokeBorder(.background, lineWidth: 2))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose profile picture")
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task {
                if let data = try? await picked.loadTransferable(type: Data.self) {
                    jpeg = await Task.detached { AvatarImage.jpeg(from: data) }.value
                }
            }
        }
    }
}

/// First open: pick a name and, if you like, a picture.
struct LeagueRegisterView: View {
    @Environment(\.palette) private var palette
    @State private var name = ""
    @State private var jpeg: Data?
    @State private var working = false
    private var store: FriendsStore {
        .shared
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 8) {
                    Text("⚔️").font(.system(size: 64))
                    Text("Reading Arena").font(.largeTitle.weight(.heavy))
                    Text("Duel your friends chapter by chapter. Level up, climb the season tiers, "
                        + "finish daily quests and win weekly challenges. Everyone starts at 0.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                AvatarPicker(name: name, currentURL: nil, jpeg: $jpeg)
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Your name", text: $name)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(14)
                        .themedCard(padding: 0, cornerRadius: 14)
                        .submitLabel(.join)
                        .onSubmit(register)
                    Text("1–24 characters. Your friends see this name and picture.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                Button(action: register) {
                    Group {
                        if working {
                            ProgressView().tint(palette.onPrimary)
                        } else {
                            Text("Enter the Arena").font(.headline)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(palette.onPrimary)
                .disabled(FriendsProfile.validName(name) == nil || working)
                Text("Only chapters you read from now on (series, chapter, time and genres) are shared, "
                    + "and only with the other players in the Arena.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }

    private func register() {
        guard !working, FriendsProfile.validName(name) != nil else { return }
        working = true
        Task {
            _ = await store.register(name: name, avatarJPEG: jpeg)
            working = false
        }
    }
}
