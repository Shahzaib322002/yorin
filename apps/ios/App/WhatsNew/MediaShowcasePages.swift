import SwiftUI

/// Page two: the mode chip switching, and the library under it changing with it.
struct ShowcaseModesPage: View {
    let tick: Int

    var body: some View {
        let mode = ShowcaseModes.mode(tick)
        VStack(spacing: 22) {
            ShowcaseDevice {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        HStack(spacing: 5) {
                            Image(systemName: mode.systemImage).foregroundStyle(mode.tint)
                                .contentTransition(.symbolEffect(.replace))
                            Text(mode.title).font(.subheadline.weight(.semibold)).contentTransition(.interpolate)
                            Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.thinMaterial, in: Capsule())
                        .scaleEffect(tick.isMultiple(of: 3) ? 1.06 : 1)
                        Spacer()
                        Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary)
                    }
                    Text(mode == .manga ? "Library" : mode.title)
                        .font(.title2.weight(.bold))
                        .contentTransition(.interpolate)
                    if mode.isMedia {
                        MediaPlaceholder(seed: "\(mode.rawValue)-continue")
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(alignment: .bottom) {
                                MediaProgressBar(value: 0.62, tint: mode.tint).padding(10)
                            }
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(0 ..< (mode.isMedia ? 3 : 6), id: \.self) { index in
                            ShowcasePoster(seed: "\(mode.rawValue)-\(index)", systemImage: mode.systemImage)
                        }
                    }
                }
                .id(mode)
                .transition(.opacity)
            }
            .frame(height: 400)
            .accessibilityHidden(true)
            ShowcaseHeading(
                title: "One chip, three modes",
                detail: "Manga, Anime and Movies & TV each keep their own library, recents, browse and search. "
                    + "Tap the chip at the top to switch. On a keyboard: ⌃⌘1, 2, 3.",
                systemImage: "rectangle.stack.badge.play.fill"
            )
        }
    }
}

/// Page three: the player's gestures, played one after another.
struct ShowcasePlayerPage: View {
    let tick: Int

    private static let gestures: [(String, String)] = [
        ("Double-tap to seek", "goforward.10"),
        ("Swipe for volume", "speaker.wave.3.fill"),
        ("Hold for 2×", "forward.fill"),
        ("Pinch to fill", "arrow.up.left.and.arrow.down.right"),
    ]

    var body: some View {
        let step = tick % Self.gestures.count
        VStack(spacing: 22) {
            ShowcaseVideo(seed: "player") {
                ZStack {
                    switch step {
                    case 0:
                        HStack {
                            Spacer()
                            VStack(spacing: 4) {
                                Image(systemName: "goforward.10").font(.title)
                                Text("+10 s").font(.caption.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .frame(width: 120, height: 120)
                            .background(.white.opacity(0.15), in: Circle())
                            .padding(.trailing, 10)
                        }
                    case 1:
                        HStack {
                            Spacer()
                            VStack(spacing: 8) {
                                Image(systemName: "speaker.wave.3.fill")
                                Capsule().fill(.white.opacity(0.25)).frame(width: 6, height: 90)
                                    .overlay(alignment: .bottom) {
                                        Capsule().fill(.white).frame(width: 6, height: 70)
                                    }
                                Text("140%").font(.caption2.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.trailing, 26)
                        }
                    case 2:
                        Label("2×", systemImage: "forward.fill")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .frame(maxHeight: .infinity, alignment: .top)
                            .padding(.top, 14)
                    default:
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.largeTitle)
                            .foregroundStyle(.white)
                            .scaleEffect(1.2)
                    }
                }
                .id(step)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
            .accessibilityHidden(true)
            VStack(spacing: 8) {
                ForEach(Array(Self.gestures.enumerated()), id: \.offset) { index, gesture in
                    HStack(spacing: 12) {
                        Image(systemName: gesture.1).frame(width: 26)
                        Text(gesture.0).font(.subheadline.weight(.semibold))
                        Spacer()
                        if index == step {
                            Image(systemName: "hand.tap.fill").foregroundStyle(.tint).transition(.scale)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        index == step ? Color.purple.opacity(0.16) : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
            }
            ShowcaseHeading(
                title: "A player that feels native",
                detail: "Glass controls like the reader, subtitles from the source, quality and server switching, "
                    + "and it remembers where you stopped."
            )
        }
    }
}

/// Page four: the seek bar with its opening marked, the Skip intro pill, then Up next.
struct ShowcaseSkipPage: View {
    let tick: Int

    var body: some View {
        let phase = tick % 4
        let position: CGFloat = [0.08, 0.2, 0.55, 0.97][phase]
        VStack(spacing: 22) {
            ShowcaseVideo(seed: "skip") {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        if phase == 1 {
                            Label("Skip intro", systemImage: "forward.end.fill")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.white, in: Capsule())
                                .foregroundStyle(.black)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                        if phase == 3 {
                            HStack(spacing: 10) {
                                MediaPlaceholder(seed: "next")
                                    .frame(width: 64, height: 36)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading) {
                                    Text("Up next in 5").font(.caption.weight(.bold))
                                    Text("S1·E6").font(.caption2).opacity(0.8)
                                }
                            }
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.3)).frame(height: 4)
                            Capsule().fill(.orange.opacity(0.9))
                                .frame(width: proxy.size.width * 0.18, height: 4)
                                .offset(x: proxy.size.width * 0.1)
                            Capsule().fill(.white).frame(width: proxy.size.width * position, height: 4)
                            Circle().fill(.white).frame(width: 12).offset(x: proxy.size.width * position - 6)
                        }
                    }
                    .frame(height: 12)
                }
                .padding(14)
            }
            .accessibilityHidden(true)
            ShowcaseHeading(
                title: "Skip the intro. Keep going.",
                detail: "Openings and endings are marked on the seek bar. Skip them in one tap, and the next "
                    + "episode lines up on its own.",
                systemImage: "forward.end.alt.fill"
            )
        }
    }
}

/// Page five: sources from repos, verified or not, sub/dub, and failover finding a stream.
struct ShowcaseSourcesPage: View {
    let tick: Int

    var body: some View {
        let failed = tick % 3 >= 1
        let playing = tick % 3 == 2
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                sourceCard("Anime source", detail: "From a repository you added", verified: true)
                sourceCard("Another source", detail: "Same repository", verified: true)
                sourceCard("Community repo", detail: "Added by you", verified: false)
            }
            HStack(spacing: 10) {
                serverPill("Server 1", state: failed ? .failed : .trying)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                serverPill("Server 2", state: playing ? .playing : (failed ? .trying : .waiting))
            }
            .animation(.snappy, value: tick)
            HStack(spacing: 0) {
                ForEach(["Sub", "Dub"], id: \.self) { kind in
                    let selected = (kind == "Sub") == tick.isMultiple(of: 2)
                    Text(kind)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(selected ? Color.teal.opacity(0.25) : .clear, in: Capsule())
                }
            }
            .padding(3)
            .background(.primary.opacity(0.06), in: Capsule())
            .frame(width: 200)
            ShowcaseHeading(
                title: "Sources you choose",
                detail: "Install anime sources from repos. Long-press Play to pick a server, flip between sub and "
                    + "dub, and if a server fails the next one takes over.",
                systemImage: "server.rack"
            )
        }
    }

    private func sourceCard(_ name: String, detail: String, verified: Bool) -> some View {
        HStack(spacing: 12) {
            MediaSourceIcon(url: nil, name: name)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if verified {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.teal)
            } else {
                UnverifiedBadge()
            }
        }
        .padding(12)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private enum ServerState {
        case waiting, trying, failed, playing
    }

    private func serverPill(_ title: String, state: ServerState) -> some View {
        HStack(spacing: 6) {
            switch state {
            case .waiting: Image(systemName: "circle.dashed").foregroundStyle(.secondary)
            case .trying: ProgressView().controlSize(.mini)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            case .playing: Image(systemName: "play.circle.fill").foregroundStyle(.green)
            }
            Text(state == .playing ? "Playing" : title).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.primary.opacity(0.06), in: Capsule())
    }
}

/// Page six: what comes in the next updates.
struct ShowcaseNextPage: View {
    let tick: Int

    var body: some View {
        VStack(spacing: 18) {
            ShowcaseHeading(
                title: "And there's more coming",
                detail: "This is the first batch. Next up:",
                systemImage: "sparkles"
            )
            teaser(
                "Tracking",
                detail: "AniList, MAL and Kitsu update as you watch, with Undo.",
                systemImage: "arrow.triangle.2.circlepath",
                color: .blue
            ) {
                HStack(spacing: 6) {
                    Text("AL").font(.caption2.weight(.heavy)).foregroundStyle(.white)
                        .frame(width: 20, height: 20).background(.blue, in: RoundedRectangle(cornerRadius: 5))
                    Text("Watching · \(5 + tick % 3)/28 · ★8").font(.caption.weight(.semibold))
                        .contentTransition(.numericText())
                    Image(systemName: "checkmark").font(.caption2.weight(.bold)).foregroundStyle(.green)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.primary.opacity(0.06), in: Capsule())
            }
            teaser(
                "Discover",
                detail: "Trending, this season and what airs today, with reminders.",
                systemImage: "safari.fill",
                color: .pink
            ) {
                HStack(spacing: 6) {
                    ForEach(0 ..< 4, id: \.self) { index in
                        MediaPlaceholder(seed: "discover-\((index + tick) % 7)")
                            .frame(width: 44, height: 62)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            teaser(
                "Stremio add-ons",
                detail: "Shows and movies from the add-ons you paste in.",
                systemImage: "puzzlepiece.extension.fill",
                color: .orange
            ) {
                Label("Paste an add-on URL", systemImage: "link")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.orange.opacity(0.15), in: Capsule())
            }
        }
    }

    private func teaser(
        _ title: String,
        detail: String,
        systemImage: String,
        color: Color,
        @ViewBuilder visual: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                SettingsIcon(systemImage: systemImage, color: color, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            visual()
                .accessibilityHidden(true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// A rounded "phone screen" frame for mock screens.
struct ShowcaseDevice<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(.background.opacity(0.85), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(
                .primary.opacity(0.1),
                lineWidth: 1
            ))
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
    }
}

/// A 16:9 mock video with content laid over it.
struct ShowcaseVideo<Overlay: View>: View {
    let seed: String
    @ViewBuilder var overlay: () -> Overlay

    var body: some View {
        MediaPlaceholder(seed: seed, systemImage: "")
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(Color.black.opacity(0.25))
            .overlay { overlay() }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
    }
}
