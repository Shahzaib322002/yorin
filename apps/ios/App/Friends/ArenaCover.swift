import SwiftUI

/// A cover someone in the Arena read or suggested: the shared thumbnail first, then the original
/// URL, then a placeholder made from the title — never a broken image.
struct ArenaCover: View {
    let key: String?
    let url: String?
    let title: String
    var cornerRadius: CGFloat = 6

    @State private var image: UIImage?
    @State private var failed = false

    private var candidates: [String] {
        FriendsCoverPath.candidates(key: key, coverURL: url, base: FriendsConfig.current?.baseURL)
    }

    var body: some View {
        Color(hex: 0x888888).opacity(0.12)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if failed || candidates.isEmpty {
                    CoverPlaceholder(title: title)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: candidates) { await load() }
    }

    private func load() async {
        image = nil
        failed = false
        for candidate in candidates {
            if let loaded = try? await ImageLoader.shared.image(for: candidate, referer: nil) {
                image = loaded
                return
            }
        }
        failed = true
    }
}

/// A gradient from the title's hash with its initials.
struct CoverPlaceholder: View {
    let title: String

    var body: some View {
        let hue = FriendsCoverPath.hue(title)
        GeometryReader { proxy in
            LinearGradient(
                colors: [
                    Color(hue: hue, saturation: 0.55, brightness: 0.85),
                    Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.45),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay {
                Text(FriendsCoverPath.initials(title))
                    .font(.system(size: max(proxy.size.width * 0.32, 9), weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            }
        }
        .accessibilityHidden(true)
    }
}

extension FriendsStore {
    /// Publishes covers of uploaded reads through the Arena's client (nil without one).
    static func coverLookup(app: AppModel, service: any FriendsService) -> CoverLookup? {
        guard let uploader = service as? any CoverUploadService else { return nil }
        return { series in
            let candidates = await coverCandidates(series, app: app)
            return await CoverPublisher.shared.publish(candidates, service: uploader)
        }
    }

    /// The cover this app shows for each series (a custom one included) and its referer.
    static func coverCandidates(_ series: [CoverSeries], app: AppModel) async -> [CoverCandidate] {
        var candidates: [CoverCandidate] = []
        for item in series {
            let manga = try? await app.database.manga(url: item.mangaURL, source: item.sourceID)
            guard let local = manga?.coverURL ?? item.thumbnailURL else { continue }
            candidates.append(CoverCandidate(
                key: item.key,
                localURL: local,
                referer: app.referer(sourceID: item.sourceID)
            ))
        }
        return candidates
    }
}
