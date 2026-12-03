import SwiftUI

/// A loop's position from 0 to 1 every `period` seconds, for motion that runs continuously (the sync line, the QR
/// scan line). Frozen at `still` with Reduce Motion on.
private struct LoopPhase<Content: View>: View {
    var period: Double = 1.6
    var still: Double = 0.5
    @ViewBuilder var content: (Double) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            content(reduceMotion ? still : (time / period).truncatingRemainder(dividingBy: 1))
        }
    }
}

// MARK: Page 1: your library, everywhere

/// The phone, an iPad or computer, and a TV, with the sync running both ways between them, and what keeps in step.
struct AccountSyncPage: View {
    let tick: Int

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private static let devices: [(symbol: String, label: String)] = [
        ("iphone", "Phone"),
        ("laptopcomputer", "iPad & computer"),
        ("tv", "TV"),
    ]
    private static let synced: [(symbol: String, label: String, value: String)] = [
        ("books.vertical.fill", "Library", "248 titles"),
        ("bookmark.fill", "Reading", "Ch. 112 · page 8"),
        ("play.circle.fill", "Watching", "S2 · E5 at 14:02"),
    ]

    var body: some View {
        VStack(spacing: 26) {
            HStack(spacing: 0) {
                ForEach(Array(Self.devices.enumerated()), id: \.offset) { index, device in
                    deviceTile(device.symbol, label: device.label, lit: tick % 3 == index)
                    if index < Self.devices.count - 1 {
                        SyncWire(offset: Double(index) * 0.35)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 26)
                    }
                }
            }
            .padding(.top, 20)
            .accessibilityHidden(true)
            VStack(spacing: 0) {
                ForEach(Array(Self.synced.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 12) {
                        Image(systemName: row.symbol)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.tint))
                        Text(row.label).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(row.value).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        Image(systemName: tick % 4 > index ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath")
                            .foregroundStyle(tick % 4 > index ? Color.green : .secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    if index < Self.synced.count - 1 {
                        Divider().padding(.leading, 54)
                    }
                }
            }
            .background(
                palette.card(dark: colorScheme == .dark),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("New · Yorin account (beta)")
                    .font(.footnote.weight(.bold))
                    .textCase(.uppercase)
                    .foregroundStyle(.tint)
                ShowcaseHeading(
                    title: "Your library, everywhere",
                    detail: "Sign in with Google or Discord and your library, chapters and episodes stay in step on "
                        + "your phone, iPad, computer and TV. Pick up exactly where you stopped."
                )
            }
        }
    }

    private func deviceTile(_ symbol: String, label: String, lit: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(lit ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .frame(width: 74, height: 74)
                .background(
                    palette.card(dark: colorScheme == .dark),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(lit ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.08)), lineWidth: 2)
                )
                .shadow(color: lit ? palette.primary.opacity(0.35) : .black.opacity(0.08), radius: lit ? 14 : 6, y: 4)
                .scaleEffect(lit ? 1.07 : 1)
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(width: 84)
    }
}

/// A line between two devices with a dot running each way.
private struct SyncWire: View {
    let offset: Double

    var body: some View {
        GeometryReader { proxy in
            LoopPhase(period: 1.4, still: 0.5) { phase in
                let forward = (phase + offset).truncatingRemainder(dividingBy: 1)
                let back = 1 - (phase + offset + 0.5).truncatingRemainder(dividingBy: 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.tint.opacity(0.22))
                        .frame(height: 3)
                    dot.offset(x: forward * (proxy.size.width - 8))
                    dot.opacity(0.55).offset(x: back * (proxy.size.width - 8))
                }
                .frame(maxHeight: .infinity)
            }
        }
        .frame(height: 74)
        .padding(.horizontal, 2)
    }

    private var dot: some View {
        Circle()
            .fill(.tint)
            .frame(width: 8, height: 8)
            .shadow(color: .accentColor.opacity(0.6), radius: 4)
    }
}

// MARK: Page 2: sign in with your phone

/// A QR code with a scan line and the pair code under it, and the phone approving it.
struct AccountPhonePage: View {
    let tick: Int

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let approved = tick % 4 == 3
        VStack(spacing: 26) {
            HStack(alignment: .center, spacing: 16) {
                VStack(spacing: 10) {
                    ShowcaseQR()
                        .frame(width: 132, height: 132)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
                    VStack(spacing: 2) {
                        Text("Code on both screens").font(.caption2).foregroundStyle(.secondary)
                        pairCode.font(.title3.weight(.bold).monospacedDigit())
                    }
                }
                phone(approved: approved)
            }
            .padding(.top, 14)
            .accessibilityHidden(true)
            ShowcaseHeading(
                title: "Sign in with your phone",
                detail: "No passwords to type. Another device shows a QR code: scan it with your camera and approve "
                    + "it here when the four digits match. Signing this phone in works the same way the other way round.",
                systemImage: "qrcode.viewfinder"
            )
        }
    }

    private var pairCode: some View {
        HStack(spacing: 6) {
            ForEach(Array("4143".enumerated()), id: \.offset) { _, digit in
                Text(String(digit))
            }
        }
    }

    private func phone(approved: Bool) -> some View {
        VStack(spacing: 10) {
            Capsule().fill(.primary.opacity(0.15)).frame(width: 36, height: 4).padding(.top, 2)
            Image(systemName: approved ? "checkmark.circle.fill" : "tv")
                .font(.title)
                .foregroundStyle(approved ? Color.green : .primary)
                .contentTransition(.symbolEffect(.replace))
                .frame(height: 34)
            Text(approved ? "Signed in" : "Sign in Living room TV?")
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.center)
                .contentTransition(.interpolate)
                .frame(height: 32)
            pairCode
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.secondary)
            Text(approved ? "Done" : "Approve")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(Capsule().fill(approved ? Color.green : palette.primary))
                .scaleEffect(tick % 4 == 2 ? 0.92 : 1)
                .contentTransition(.interpolate)
        }
        .padding(12)
        .frame(width: 136, height: 216, alignment: .top)
        .background(palette.card(dark: colorScheme == .dark), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 2))
        .shadow(color: .black.opacity(0.15), radius: 14, y: 8)
    }
}

/// A fixed QR-looking pattern (not a real code), with a scan line running over it.
private struct ShowcaseQR: View {
    private static let size = 9
    private static let cells: [Bool] = (0 ..< size * size).map { index in
        let row = index / size
        let column = index % size
        let finder = (row < 3 && column < 3) || (row < 3 && column > 5) || (row > 5 && column < 3)
        // The three corner finders are drawn whole, as a square in a square.
        return !finder && (row * 7 + column * 13 + row * column) % 3 == 0
    }

    var body: some View {
        ZStack {
            Canvas { context, size in
                let cell = size.width / CGFloat(Self.size)
                for (index, on) in Self.cells.enumerated() where on {
                    let rect = CGRect(
                        x: CGFloat(index % Self.size) * cell,
                        y: CGFloat(index / Self.size) * cell,
                        width: cell,
                        height: cell
                    ).insetBy(dx: 0.6, dy: 0.6)
                    context.fill(Path(roundedRect: rect, cornerRadius: cell * 0.2), with: .color(.black))
                }
                for origin in [CGPoint(x: 0, y: 0), CGPoint(x: 6, y: 0), CGPoint(x: 0, y: 6)] {
                    let outer = CGRect(x: origin.x * cell, y: origin.y * cell, width: cell * 3, height: cell * 3)
                        .insetBy(dx: 0.6, dy: 0.6)
                    context.fill(Path(roundedRect: outer, cornerRadius: cell * 0.5), with: .color(.black))
                    context.fill(
                        Path(roundedRect: outer.insetBy(dx: cell * 0.45, dy: cell * 0.45), cornerRadius: cell * 0.3),
                        with: .color(.white)
                    )
                    context.fill(
                        Path(roundedRect: outer.insetBy(dx: cell * 0.85, dy: cell * 0.85), cornerRadius: cell * 0.2),
                        with: .color(.black)
                    )
                }
            }
            GeometryReader { proxy in
                LoopPhase(period: 2.2, still: 0.5) { phase in
                    // Down and back up.
                    let position = phase < 0.5 ? phase * 2 : 2 - phase * 2
                    LinearGradient(colors: [.green.opacity(0), .green.opacity(0.45)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 26)
                        .overlay(alignment: .bottom) { Rectangle().fill(.green).frame(height: 2) }
                        .offset(y: position * (proxy.size.height - 26))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: Page 3: friends

/// Friends' avatars overlapping, a recommendation landing, and a friend request.
struct AccountFriendsPage: View {
    let tick: Int

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private static let friends: [(initial: String, color: Color)] = [("M", .pink), ("K", .indigo), ("A", .orange)]

    var body: some View {
        VStack(spacing: 24) {
            HStack(spacing: -18) {
                ForEach(Array(Self.friends.enumerated()), id: \.offset) { index, friend in
                    Text(friend.initial)
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 66, height: 66)
                        .background(Circle().fill(friend.color.gradient))
                        .overlay(Circle().strokeBorder(palette.background, lineWidth: 3))
                        .offset(y: tick % 3 == index ? -6 : 0)
                        .zIndex(Double(3 - index))
                }
            }
            .padding(.top, 18)
            .accessibilityHidden(true)
            VStack(spacing: 10) {
                recommendation
                    .scaleEffect(tick.isMultiple(of: 2) ? 1.02 : 1)
                if tick % 4 >= 2 {
                    request.transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .frame(minHeight: 190, alignment: .top)
            .accessibilityHidden(true)
            ShowcaseHeading(
                title: "Friends",
                detail: "Add friends with a short code and recommend titles from any page. What they send waits at "
                    + "the top of your library. Sharing what you add is off unless you turn it on.",
                systemImage: "person.2.fill"
            )
        }
    }

    private var recommendation: some View {
        HStack(spacing: 12) {
            ShowcasePoster(seed: "friends-rec", systemImage: "play.fill")
                .frame(width: 58)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle().fill(.pink).frame(width: 7, height: 7)
                    Text("Mika recommends").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text("Moonlit Library").font(.headline)
                Text("“You'll love this one, start with E1.”")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "paperplane.fill").foregroundStyle(.tint)
        }
        .padding(12)
        .background(palette.card(dark: colorScheme == .dark), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.1), radius: 10, y: 5)
    }

    private var request: some View {
        HStack(spacing: 10) {
            Text("K")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.indigo.gradient))
            Text("Kai wants to be friends").font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
            Text("Accept")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(palette.primary))
        }
        .padding(10)
        .background(palette.card(dark: colorScheme == .dark), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: Page 4: where to turn it on

/// A mock of Settings: the Yorin account row at the top pulses and opens, the beta switch turns on, and the sign-in
/// buttons appear.
struct AccountPlacePage: View {
    let tick: Int

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // 0–1: Settings with the row pulsing, 2: the account page, 3–5: switched on with the buttons.
        let phase = tick % 6
        VStack(spacing: 22) {
            ShowcaseDevice {
                ZStack(alignment: .top) {
                    if phase < 2 {
                        settingsList(tapping: phase == 1)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    } else {
                        accountPage(on: phase >= 3)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .frame(height: 360)
            .accessibilityHidden(true)
            ShowcaseHeading(
                title: "Where to turn it on",
                detail: "Settings › Yorin account, right at the top. Switch on Yorin account (beta) and sign in. "
                    + "Friends sit just under it once you're in.",
                systemImage: "gearshape.fill"
            )
        }
    }

    private var card: Color {
        palette.card(dark: colorScheme == .dark)
    }

    private func settingsList(tapping: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Settings").font(.title2.weight(.bold))
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                Text("Search settings")
                Spacer()
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.white, Color.indigo.gradient)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Yorin account").font(.headline)
                    Text("Sync your library (beta)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: tapping ? "hand.tap.fill" : "chevron.right")
                    .font(tapping ? .title3 : .footnote.weight(.semibold))
                    .foregroundStyle(tapping ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(12)
            .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.tint, lineWidth: 2)
                    .padding(-3)
                    .opacity(tapping ? 1 : 0.55)
            )
            .scaleEffect(tapping ? 0.97 : 1)
            VStack(spacing: 0) {
                mockRow("eyeglasses", Color(white: 0.4), "Incognito mode")
                Divider().padding(.leading, 44)
                mockRow("play.rectangle.fill", .pink, "Anime, Movies & TV")
                Divider().padding(.leading, 44)
                mockRow("tray.and.arrow.down.fill", .blue, "Download manager")
                Divider().padding(.leading, 44)
                mockRow("tv", .indigo, "Send to TV")
            }
            .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(0.55)
        }
    }

    private func mockRow(_ symbol: String, _ color: Color, _ title: String) -> some View {
        HStack(spacing: 12) {
            SettingsIcon(systemImage: symbol, color: color, size: 24)
            Text(title).font(.subheadline)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }

    private func accountPage(on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                Image(systemName: "chevron.left").font(.footnote.weight(.semibold))
                Text("Settings").font(.subheadline)
                Spacer()
                Text("Yorin account").font(.subheadline.weight(.semibold))
                Spacer()
                // Balances the back button so the title sits in the middle.
                Color.clear.frame(width: 60, height: 1)
            }
            .foregroundStyle(.tint)
            HStack(spacing: 12) {
                SettingsIcon(systemImage: "person.crop.circle.fill", color: .indigo, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Yorin account (beta)").font(.subheadline.weight(.semibold))
                    Text("Cloud backup and sync, friends").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Capsule()
                    .fill(on ? Color.green : Color.primary.opacity(0.15))
                    .frame(width: 46, height: 28)
                    .overlay(alignment: on ? .trailing : .leading) {
                        Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                    }
            }
            .padding(12)
            .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if on {
                VStack(spacing: 8) {
                    signInButton("G", "Continue with Google", Color(red: 0.26, green: 0.52, blue: 0.96))
                    signInButton("D", "Continue with Discord", Color(red: 0.35, green: 0.40, blue: 0.95))
                    HStack(spacing: 8) {
                        Image(systemName: "qrcode")
                        Text("Sign in with another device")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
                    .padding(.top, 4)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func signInButton(_ mark: String, _ title: String, _ color: Color) -> some View {
        HStack(spacing: 10) {
            Text(mark)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color))
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: Page 5: the highlights

/// The release's highlights as the plain What's new list, with the account card and its Set up button.
struct AccountHighlightsPage: View {
    let notes: ReleaseNotes
    let setUp: () -> Void

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.tint)
                    .symbolEffect(.bounce, value: revealed)
                Text("What's new in \(Brand.name)")
                    .font(.title.weight(.bold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(notes.title)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
                if let date = Calendar.current.date(from: notes.date) {
                    Text("\(notes.version.map { "Version \($0) · " } ?? "")\(date.formatted(.dateTime.month(.wide).year()))")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
            setUpCard
            VStack(spacing: 10) {
                ForEach(Array(notes.highlights.enumerated()), id: \.element.id) { index, highlight in
                    row(highlight)
                        .opacity(revealed || reduceMotion ? 1 : 0)
                        .offset(y: revealed || reduceMotion ? 0 : 12)
                        .animation(
                            reduceMotion ? nil : .smooth(duration: 0.4).delay(0.05 * Double(index)),
                            value: revealed
                        )
                }
            }
        }
        .onAppear { revealed = true }
    }

    private var setUpCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                SettingsIcon(systemImage: "person.crop.circle.fill", color: .indigo, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Yorin account (beta)").font(.headline)
                    Text("Optional. Tracker logins, add-ons and downloads stay on this device.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("Set up", action: setUp)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("whatsnew.accounts.setup")
            }
            .padding(14)
            .background(
                palette.card(dark: colorScheme == .dark),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.tint.opacity(0.35)))
            Text("Settings › Yorin account, any time.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.leading, 16)
        }
    }

    private func row(_ highlight: ReleaseNotes.Highlight) -> some View {
        HStack(alignment: .top, spacing: 14) {
            SettingsIcon(systemImage: highlight.systemImage, color: highlight.color, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(highlight.title).font(.headline)
                Text(highlight.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(
            palette.card(dark: colorScheme == .dark),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}
