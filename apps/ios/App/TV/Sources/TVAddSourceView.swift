import MediaCore
import MediaRuntime
import SwiftUI

/// "Add an add-on" and "Add a repository": one address field (the tvOS keyboard, or dictation and the iPhone
/// keyboard), a check that fetches it, what was found, and the button that adds it.
struct TVAddSourceView: View {
    let kind: TVAddKind
    let model: TVSourcesModel
    let close: () -> Void
    @Environment(TVModel.self) private var app
    @State private var address = ""
    @State private var phase = Phase.idle
    @FocusState private var field: Bool

    enum Phase: Equatable {
        case idle
        case checking
        case addon(TVSourcesModel.AddonPreview)
        case repo(name: String, count: Int)
        case failed(String)
        case done(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TVTheme.space4) {
            Text(kind == .addon ? "Add an add-on" : "Add a repository")
                .font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text)
            Text(kind == .addon
                ? "Type the add-on's address, the one that ends in manifest.json."
                : "Type the repository's address. Yorin lists the sources it offers.")
                .font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
            TextField(
                kind == .addon ? "https://example.com/manifest.json" : "https://example.com/index.json",
                text: $address
            )
            .font(TVTheme.Fonts.body)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            .focused($field)
            .onSubmit { Task { await check() } }
            .disabled(phase == .checking)
            result
            HStack(spacing: TVTheme.space3) {
                primary
                Button(isDone ? "Done" : "Cancel", action: close).tvFocusable("add.close")
            }
        }
        .padding(TVTheme.space6)
        .frame(maxWidth: 1400, maxHeight: .infinity, alignment: .leading)
        .frame(maxWidth: .infinity)
        .background(TVTheme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onChange(of: address) {
            if case .idle = phase {} else if !isDone {
                phase = .idle
            }
        }
        #if DEBUG
        .task {
            guard TVSeed.enabled, let sample = TVSeed.value("-tvAddress") else { return }
            address = sample
            try? await Task.sleep(for: .milliseconds(400))
            if CommandLine.arguments.contains("-tvAddCheck") {
                phase = TVSeed.addPreview(kind)
            }
        }
        #endif
    }

    private var isDone: Bool {
        if case .done = phase {
            return true
        }
        return false
    }

    @ViewBuilder
    private var primary: some View {
        switch phase {
        case let .addon(preview):
            Button(preview.replaces ? "Replace add-on" : "Add add-on") { Task { await addAddon(preview) } }
                .buttonStyle(TVPrimaryButtonStyle()).tvFocusable("add.confirm")
        case .repo:
            Button("Add repository") { Task { await addRepo() } }
                .buttonStyle(TVPrimaryButtonStyle()).tvFocusable("add.confirm")
        case .done:
            EmptyView()
        default:
            Button(phase == .checking ? "Checking…" : "Check address") { Task { await check() } }
                .buttonStyle(TVPrimaryButtonStyle())
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || phase == .checking)
                .tvFocusable("add.check")
        }
    }

    @ViewBuilder
    private var result: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .checking:
            HStack(spacing: TVTheme.space2) {
                ProgressView()
                Text("Looking it up…").font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
            }
        case let .addon(preview):
            card(
                title: preview.manifest.name,
                lines: [
                    "Version \(preview.manifest.version)",
                    TVSourcesView.summary(preview.manifest),
                    preview.replaces ? "Already installed: this replaces it." : "",
                ]
            )
        case let .repo(name, count):
            card(title: name, lines: ["\(count) source\(count == 1 ? "" : "s") available"])
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(TVTheme.Fonts.body).foregroundStyle(Color.orange).frame(maxWidth: 1300, alignment: .leading)
        case let .done(message):
            Label(message, systemImage: "checkmark.circle.fill")
                .font(TVTheme.Fonts.bodyMedium).foregroundStyle(TVTheme.text)
        }
    }

    private func card(title: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(TVTheme.Fonts.rowTitle).foregroundStyle(TVTheme.text)
            ForEach(lines.filter { !$0.isEmpty }, id: \.self) {
                Text($0).font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary)
            }
        }
        .padding(TVTheme.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: TVTheme.cornerRadius).fill(TVTheme.surface))
    }

    private func check() async {
        phase = .checking
        do {
            if kind == .addon {
                phase = try await .addon(model.previewAddon(address, app: app))
            } else {
                let result = MediaRepoInput.validate(address, existing: model.repos.map(\.url))
                switch result {
                case let .failure(problem):
                    phase = .failed(MediaRepoInput.message(problem))
                case let .success(url):
                    let index = try await app.media.manager.fetchIndex(url, reload: true)
                    phase = .repo(name: index.name, count: index.entries.count)
                }
            }
        } catch {
            phase = .failed(TVPlayerModel.text(error))
        }
    }

    private func addAddon(_ preview: TVSourcesModel.AddonPreview) async {
        do {
            try await model.install(preview, app: app)
            phase = .done("\(preview.manifest.name) added")
        } catch {
            phase = .failed(TVPlayerModel.text(error))
        }
    }

    private func addRepo() async {
        do {
            let index = try await model.addRepository(address, app: app)
            phase = .done("\(index.name) added. Open it to install sources.")
        } catch {
            phase = .failed(TVPlayerModel.text(error))
        }
    }
}
