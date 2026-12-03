import SwiftUI

/// What's new for the Yorin account (0.22.7), as the desktop's accounts intro: four animated pages (devices in sync,
/// signing in with the phone, friends, where to turn it on), then the release's highlights with a Set up button that
/// opens Settings › Yorin account.
struct AccountShowcaseView: View {
    let notes: ReleaseNotes

    enum Page: Int, CaseIterable, Identifiable {
        case sync, phone, friends, place, list

        var id: Int {
            rawValue
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page = .sync
    /// Drives every page's loop; stays 0 with Reduce Motion on.
    @State private var tick = 0

    init(notes: ReleaseNotes) {
        self.notes = notes
        #if DEBUG
            // Screenshots: `-uitest-whatsnew-page 3` opens on the fourth page.
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-uitest-whatsnew-page"), index + 1 < arguments.count,
               let start = Int(arguments[index + 1]).flatMap(Page.init(rawValue:)) {
                _page = State(initialValue: start)
            }
        #endif
    }

    var body: some View {
        ZStack {
            ShowcaseBackdrop(tint: tint, tick: tick)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                TabView(selection: $page) {
                    ForEach(Page.allCases) { page in
                        ScrollView {
                            content(page)
                                .frame(maxWidth: 520)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .tag(page)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(reduceMotion ? nil : .smooth, value: page)
                bottomBar
            }
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else {
                tick = 0
                return
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.smooth(duration: 0.6)) { tick += 1 }
            }
        }
        .onChange(of: page) { Haptics.play(.selection) }
    }

    private var tint: Color {
        switch page {
        case .sync: [Color.blue, .indigo, .teal][tick % 3]
        case .phone: .green
        case .friends: .pink
        case .place: .blue
        case .list: .indigo
        }
    }

    private var topBar: some View {
        HStack {
            Label("What's new", systemImage: "sparkles")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if page != .list {
                Button("Skip") { withAnimation(.smooth) { page = .list } }
                    .font(.subheadline.weight(.semibold))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func content(_ page: Page) -> some View {
        switch page {
        case .sync: AccountSyncPage(tick: tick)
        case .phone: AccountPhonePage(tick: tick)
        case .friends: AccountFriendsPage(tick: tick)
        case .place: AccountPlacePage(tick: tick)
        case .list: AccountHighlightsPage(notes: notes, setUp: setUp)
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 14) {
            HStack(spacing: 7) {
                ForEach(Page.allCases) { dot in
                    Capsule()
                        .fill(dot == page ? palette.primary : Color.primary.opacity(0.18))
                        .frame(width: dot == page ? 22 : 7, height: 7)
                        .animation(.snappy, value: page)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Page \(page.rawValue + 1) of \(Page.allCases.count)")
            Button {
                advance()
            } label: {
                Text(page == .list ? "Done" : "Continue")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentTransition(.interpolate)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .frame(maxWidth: 520)
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    private func advance() {
        if let next = Page(rawValue: page.rawValue + 1) {
            withAnimation(.smooth) { page = next }
            return
        }
        dismiss()
    }

    private func setUp() {
        dismiss()
        AccountSettingsLink.open()
    }
}

/// Opens Settings › Yorin account from outside Settings (What's new's Set up button).
@MainActor
enum AccountSettingsLink {
    static func open() {
        Task { @MainActor in
            // After the sheet has gone, so the push isn't lost under it.
            try? await Task.sleep(for: .milliseconds(450))
            MediaTabSwitch.request(.settings)
            try? await Task.sleep(for: .milliseconds(300))
            MediaTabSwitch.shared.requestedRoute = .accountSettings
        }
    }
}

#Preview("Accounts") {
    AccountShowcaseView(notes: .latest)
}
