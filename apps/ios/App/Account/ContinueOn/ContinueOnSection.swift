import SwiftUI
import YorinAccount

/// The "Continue on" section at the top of Recents (approved board `docs/design/continue-on/Main.dc.html`): one
/// card per other device that passes the choice rules. Hidden when there are none or the account is signed out.
struct ContinueOnSection: View {
    let opening: ContinueOnOpening

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate

    var body: some View {
        let center = app.continueOn
        if app.account.isSignedIn, !center.items.isEmpty {
            Section {
                ForEach(center.items) { item in
                    ContinueOnCardView(
                        item: item,
                        isOpening: opening.opening == item.id,
                        open: {
                            opening.open(item, app: app, incognito: preferences.incognitoMode, navigate: navigate)
                        },
                        hide: { withAnimation(.snappy) { center.dismiss(item) } }
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                }
            } header: {
                header
            }
            .transition(.opacity)
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                title
                Spacer(minLength: 8)
                subtitle
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                subtitle
            }
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var title: some View {
        Text("Continue on").font(.title3.weight(.bold)).foregroundStyle(.primary)
    }

    private var subtitle: some View {
        Text("From your other devices").font(.footnote).foregroundStyle(.secondary)
    }
}

/// One card: cover, eyebrow, title, unit and position, progress, hide (44 pt) and the play button.
struct ContinueOnCardView: View {
    let item: ContinueOnCenter.Item
    let isOpening: Bool
    let open: () -> Void
    let hide: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    private var record: NowPlayingRecord {
        item.card.record
    }

    private var isMedia: Bool {
        record.kind == .media
    }

    var body: some View {
        // A running clock moves every second; a paused card only needs its "2 h ago" kept fresh.
        TimelineView(.periodic(from: .now, by: item.card.isPlaying ? 1 : 60)) { context in
            card(now: context.date)
        }
    }

    // swiftlint:disable:next function_body_length
    private func card(now: Date) -> some View {
        let nowMs = Int64(now.timeIntervalSince1970 * 1000) + app.account.clockOffset
        let position = item.card.position(at: nowMs)
        let detail = Self.detail(record: record, position: position)
        let eyebrow = Self.eyebrow(item: item, now: now, offset: app.account.clockOffset)
        let action = Self.action(record: record, position: position)
        let background = palette.card(dark: colorScheme == .dark)
        let button = Button(action: open) {
            HStack(spacing: 12) {
                CoverImage(url: record.cover, cornerRadius: 8)
                    .frame(width: 60)
                    .overlay {
                        if isOpening {
                            ProgressView().padding(8).background(.ultraThinMaterial, in: Circle())
                        }
                    }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if item.card.isPlaying {
                            Circle()
                                .fill(palette.readableAccent(on: background))
                                .frame(width: 7, height: 7)
                                .opacity(pulsing && !reduceMotion ? 0.35 : 1)
                                .animation(
                                    reduceMotion ? nil : .easeInOut(duration: 1.6).repeatForever(autoreverses: true),
                                    value: pulsing
                                )
                        }
                        Image(systemName: "display").font(.caption.weight(.semibold))
                        Text(eyebrow).font(.caption.weight(.semibold)).lineLimit(2)
                    }
                    .foregroundStyle(item.card.isPlaying ? palette.readableAccent(on: background) : Color.secondary)
                    Text(record.title ?? "")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .adaptiveLineLimit(1)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    ProgressView(value: Self.fraction(record: record, position: position))
                        .progressViewStyle(.linear)
                        .tint(palette.primary)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Room for the hide and play buttons.
                .padding(.trailing, 44)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.onPrimary)
                    .frame(width: 36, height: 36)
                    .background(palette.primary, in: Circle())
                    .padding(12)
                    .accessibilityHidden(true)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(eyebrow), \(record.title ?? ""), \(detail)")
        .accessibilityHint(action)
        .accessibilityIdentifier("continueOn.card")
        return ZStack(alignment: .topTrailing) {
            button
            Button(action: hide) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(2)
            .accessibilityLabel("Hide")
            .accessibilityHint("Hides this card until \(item.deviceName) shares something newer")
        }
        .onAppear { pulsing = true }
    }

    // MARK: Text

    /// "Playing on Living room TV", or "iPad · 2 h ago".
    static func eyebrow(item: ContinueOnCenter.Item, now: Date, offset: Int64) -> String {
        if item.card.isPlaying {
            return "Playing on \(item.deviceName)"
        }
        // `at` is on the server's clock; the device's own clock is what `ago` compares with.
        let at = item.card.record.at - offset
        return "\(item.deviceName) · \(ContinueHint.ago(at, now: now))"
    }

    /// "S1 E4 · 23:41 of 24:10", "Ch. 42 · page 14 of 31".
    static func detail(record: NowPlayingRecord, position: Int64) -> String {
        var parts: [String] = []
        if let label = record.unitLabel, !label.isEmpty {
            parts.append(label)
        }
        if record.kind == .media {
            let clock = WatchContinueHint.clock(position)
            parts.append(record.length > 0 ? "\(clock) of \(WatchContinueHint.clock(record.length))" : clock)
        } else {
            parts.append(record.length > 0 ? "page \(position + 1) of \(record.length)" : "page \(position + 1)")
        }
        return parts.joined(separator: " · ")
    }

    static func fraction(record: NowPlayingRecord, position: Int64) -> Double {
        guard record.length > 0 else { return 0 }
        let done = record.kind == .media ? position : position + 1
        return min(1, max(0, Double(done) / Double(record.length)))
    }

    /// "Watch here from 23:41", "Read here from page 14".
    static func action(record: NowPlayingRecord, position: Int64) -> String {
        record.kind == .media
            ? "Watch here from \(WatchContinueHint.clock(position))"
            : "Read here from page \(position + 1)"
    }
}
