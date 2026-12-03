import SwiftUI

/// A round picture (a character or a voice actor), with a soft placeholder.
struct ShowAvatar: View {
    let url: String?
    let size: CGFloat

    @State private var image: UIImage?

    var body: some View {
        Circle()
            .fill(.primary.opacity(0.08))
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.fill").foregroundStyle(.secondary)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .task(id: url) { image = await MediaImages.load(url) }
            .accessibilityHidden(true)
    }
}

/// Cast: AniList's characters with their Japanese voice actors (the first 10, then "Show all"), or Cinemeta's cast
/// names as plain rows.
struct ShowCastTab: View {
    let characters: [ShowCharacter]
    /// TMDB credits for movies and TV (photo, name, character).
    var people: [TMDBCastMember] = []
    let names: [String]

    @State private var expanded = false

    var body: some View {
        VStack(spacing: 0) {
            if characters.isEmpty, !people.isEmpty {
                ForEach(people) { person in
                    HStack(spacing: 14) {
                        ShowAvatar(url: person.profileURL, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(person.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if let character = person.character {
                                Text(character).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                }
            } else if characters.isEmpty {
                ForEach(names, id: \.self) { name in
                    HStack(spacing: 14) {
                        ShowAvatar(url: nil, size: 40)
                        Text(name).font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                }
            } else {
                ForEach(expanded ? characters : Array(characters.prefix(10))) { character in
                    row(character)
                }
                if !expanded, characters.count > 10 {
                    Button {
                        Motion.animate { expanded = true }
                    } label: {
                        Text("Show all \(characters.count)")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                }
            }
        }
        .padding(.top, 8)
    }

    private func row(_ character: ShowCharacter) -> some View {
        HStack(spacing: 14) {
            ShowAvatar(url: character.person.image, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(character.person.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let role = AniListShowClient.humanize(character.role) {
                    Text(role).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let actor = character.voiceActor {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(actor.name).font(.subheadline).lineLimit(1)
                    Text("Japanese").font(.footnote).foregroundStyle(.secondary)
                }
                ShowAvatar(url: actor.image, size: 40)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

/// Relations in story order; a tap looks the title up on the installed sources (a spinner shows on the row).
struct ShowRelationsTab: View {
    let relations: [ShowRelation]
    let resolving: Int64?
    let open: (ShowRelation) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(relations) { relation in
                Button {
                    open(relation)
                } label: {
                    row(relation)
                }
                .buttonStyle(.plain)
                .disabled(resolving != nil)
            }
        }
        .padding(.top, 8)
    }

    private func row(_ relation: ShowRelation) -> some View {
        HStack(spacing: 14) {
            MediaPoster(title: relation.title, coverURL: relation.cover, cornerRadius: 6)
                .frame(width: 52, height: 74)
                .clipped()
            VStack(alignment: .leading, spacing: 3) {
                Text(AniListShowClient.humanize(relation.relation) ?? "Related")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(relation.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                let meta = [
                    AniListShowClient.humanize(relation.format),
                    relation.year.map(String.init),
                    AniListShowClient.humanize(relation.status),
                ].compactMap(\.self).joined(separator: " · ")
                if !meta.isEmpty {
                    Text(meta).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if resolving == relation.anilistID {
                ProgressView()
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Finds it on your sources")
    }
}

/// Details: a card of label / value rows, then genres, tags, other titles and links.
struct ShowDetailsTab: View {
    let details: ShowDetails

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !details.rows.isEmpty {
                card
            }
            if !details.genres.isEmpty {
                chips("Genres", details.genres)
            }
            if !details.tags.isEmpty {
                chips("Tags", details.tags)
            }
            if !details.alsoKnownAs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ShowSectionTitle(title: "Also known as")
                    ForEach(details.alsoKnownAs, id: \.self) { name in
                        Text(name).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
            if !details.links.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ShowSectionTitle(title: "Links")
                    ChipFlow(spacing: 8, maxRows: 6) {
                        ForEach(details.links, id: \.url) { link in
                            Button {
                                if let url = URL(string: link.url) {
                                    openURL(url)
                                }
                            } label: {
                                Label(link.site, systemImage: "arrow.up.right")
                                    .labelStyle(TrailingIconLabel())
                                    .font(.footnote.weight(.medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(.primary.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    private var card: some View {
        VStack(spacing: 0) {
            ForEach(Array(details.rows.enumerated()), id: \.element.id) { index, row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(row.label).foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(row.value).multilineTextAlignment(.trailing)
                }
                .font(.subheadline)
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
                if index < details.rows.count - 1 {
                    Rectangle().fill(.primary.opacity(0.08)).frame(height: 0.5)
                }
            }
        }
        .padding(.horizontal, 16)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func chips(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ShowSectionTitle(title: title)
            ChipFlow(spacing: 8, maxRows: 6) {
                ForEach(items, id: \.self) { ShowChip(title: $0) }
            }
        }
    }
}

/// The label's icon after its title.
private struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}
