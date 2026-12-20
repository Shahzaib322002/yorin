import SwiftUI

/// Browse › Manga and Anime when the extensions on this iPhone wait for their runtime (board ios-ExtPaused): it failed to
/// start, or its download did. Try again starts (or downloads) it; Settings opens Sources › Manga.
struct LocalExtensionsPausedBanner: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate

    var body: some View {
        let hub = app.localExtensions
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "pause.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(palette.readableAccent(on: palette.background))
                .frame(width: 28, height: 28)
                .background(palette.primary.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Extensions on this iPhone are paused").font(.subheadline.weight(.semibold))
                Text(reason(hub))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button {
                        if case .needsRuntime = hub.runtime {
                            hub.downloadRuntime()
                        } else {
                            Task { await hub.start() }
                        }
                    } label: {
                        Text("Try again")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.onPrimary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 34)
                            .background(palette.primary, in: Capsule())
                    }
                    .accessibilityIdentifier("localExtensions.paused.retry")
                    Button { navigate(.manageSources(.manga)) } label: {
                        Text("Settings")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.readableAccent(on: palette.background))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 34)
                            .background(palette.primary.opacity(0.14), in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sourcesCard()
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("localExtensions.paused")
    }

    private func reason(_ hub: LocalExtensionsHub) -> String {
        if case .needsRuntime = hub.runtime {
            return "The extension runtime isn't downloaded yet. Your library and progress are safe."
        }
        return "The extension runtime couldn't start. Your library and progress are safe."
    }
}
