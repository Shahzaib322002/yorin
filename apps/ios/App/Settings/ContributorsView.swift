import MangaCore
import SwiftUI

/// The Contributors list: the bundled `contributors.json`, replaced by the cached or freshly fetched copy of the
/// public file when it parses (`docs/contributors.md`). Fetched only when a page that shows it opens.
@MainActor
final class ContributorsStore: ObservableObject {
    static let shared = ContributorsStore()
    static let remoteURL =
        URL(string: "https://raw.githubusercontent.com/yorinapp/yorin/main/contracts/contributors.json")!

    @Published private(set) var people: [Contributor]
    private var refreshed = false

    private static var cacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("contributors.json")
    }

    init() {
        if let cache = Self.cacheURL, let data = try? Data(contentsOf: cache), let list = Contributors.parse(data) {
            people = list
        } else if let url = Bundle.main.url(forResource: "contributors", withExtension: "json"),
                  let data = try? Data(contentsOf: url), let list = Contributors.parse(data) {
            people = list
        } else {
            people = []
        }
    }

    /// One fetch per launch; any failure keeps what is shown.
    func refresh() async {
        guard !refreshed else { return }
        refreshed = true
        var request = URLRequest(url: Self.remoteURL, timeoutInterval: 15)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let list = Contributors.parse(data) else { return }
        people = list
        if let cache = Self.cacheURL {
            try? data.write(to: cache, options: .atomic)
        }
    }
}

struct ContributorsView: View {
    @StateObject private var store = ContributorsStore.shared

    var body: some View {
        let groups = Contributors.group(store.people)
        List {
            Section("Core team") { CoreTeamRow() }
                .themedRows()
            if !groups.code.isEmpty {
                Section("Code") { ForEach(groups.code) { ContributorRow(person: $0) } }
                    .themedRows()
            }
            if !groups.ideas.isEmpty {
                Section("Ideas and reports") { ForEach(groups.ideas) { ContributorRow(person: $0) } }
                    .themedRows()
            }
            Section {} footer: {
                Text("Want to be listed? Send a pull request on GitHub, or an idea on Discord or Reddit.")
            }
        }
        .navigationTitle("Contributors")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .task { await store.refresh() }
    }
}

/// The people who make Yorin itself: the app's icon and a link to the source.
private struct CoreTeamRow: View {
    var body: some View {
        Link(destination: URL(string: "https://github.com/yorinapp/yorin")!) {
            HStack(spacing: 12) {
                YorinIcon(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Yorin core team").font(.body)
                    Text("yorinapp · GitHub").font(.footnote).foregroundStyle(.secondary)
                    Text("The main app, the server and the website").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.tertiary)
            }
            .accessibilityElement(children: .combine)
        }
        .foregroundStyle(.primary)
    }
}

private struct ContributorRow: View {
    let person: Contributor

    var body: some View {
        if let url = person.url {
            Link(destination: url) {
                HStack {
                    content
                    Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(.primary)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 12) {
            ContributorAvatar(person: person)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name).font(.body)
                Text("\(person.handle) · \(platformName)").font(.footnote).foregroundStyle(.secondary)
                ForEach(person.contributions.indices, id: \.self) { index in
                    Text(person.contributions[index].text).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var platformName: String {
        switch person.platform {
        case .github: "GitHub"
        case .reddit: "Reddit"
        case .discord: "Discord"
        case .other: "Other"
        }
    }
}

/// The person's shared picture, loaded at runtime (never bundled); the initial in a circle while it loads or fails.
private struct ContributorAvatar: View {
    let person: Contributor

    var body: some View {
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.18))
            Text(String(person.name.prefix(1)).uppercased())
                .font(.headline).foregroundStyle(Color.accentColor)
            if let avatar = person.avatar {
                AsyncImage(url: avatar) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    }
                }
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// "Suggested by <name>" for a feature's settings footer, linked when the person has a URL. Empty when nobody is
/// credited for `feature`.
struct FeatureCredit: View {
    let feature: String
    @StateObject private var store = ContributorsStore.shared

    var body: some View {
        if let person = Contributors.credit(for: feature, in: store.people) {
            if let url = person.url {
                Text("Suggested by [\(person.name)](\(url.absoluteString))")
            } else {
                Text("Suggested by \(person.name)")
            }
        }
    }
}
