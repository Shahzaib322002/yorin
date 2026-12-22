import SourceRuntime
import SwiftUI

/// One extension of a CloudStream repository: icon, name, language, types and version, with Install, Update or
/// Remove inline. An install can take a minute on a phone, so the row shows a spinner and "Installing…" until the
/// engine answers; a refusal stays on the row with Try again.
struct CloudStreamExtensionRow: View {
    let serverID: Int64
    let repoUrl: String
    let ext: YorinServerExtension

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    private var accent: Color {
        palette.readableAccent(on: palette.background)
    }

    var body: some View {
        let hub = app.yorinServer
        let state = hub.progress(serverID, ext.internalName)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                SourceIcon(name: ext.name, url: ext.iconURL.flatMap(URL.init(string:)), size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ext.name).font(.body.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 4) {
                        if ext.isInstalled, state.workingText == nil {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                        Text(detail(state))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .font(.caption)
                }
                Spacer(minLength: 4)
                trailing(state)
            }
            if case let .failed(message) = state {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(message).font(.footnote).foregroundStyle(.orange)
                    Spacer(minLength: 4)
                    if hub.restartable.contains(YorinServerHub.progressKey(serverID, ext.internalName)) {
                        Button("Restart") { restart(CloudStreamRepoLogic.actions(for: ext)[0]) }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(accent)
                    }
                    Button("Try again") { start(CloudStreamRepoLogic.actions(for: ext)[0]) }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(accent)
                }
                .padding(.leading, 52)
            } else if let error = ext.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .padding(.leading, 52)
            }
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("cloudstream.ext.\(ext.internalName)")
    }

    private func detail(_ state: CloudStreamRepoLogic.Progress) -> String {
        if let text = state.workingText {
            // What the app is doing now, when it knows ("Preparing for this iPhone…"), else the action.
            return app.yorinServer.phase[YorinServerHub.progressKey(serverID, ext.internalName)] ?? text
        }
        var parts: [String] = []
        if let language = ext.language, !language.isEmpty {
            parts.append(SourceSections.languageName(language))
        }
        if !ext.types.isEmpty {
            parts.append(ext.types.prefix(2).joined(separator: ", "))
        }
        let version = CloudStreamRepoLogic.versionLine(ext)
        if !version.isEmpty {
            parts.append(version)
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func trailing(_ state: CloudStreamRepoLogic.Progress) -> some View {
        if state.workingText != nil {
            ProgressView()
        } else {
            HStack(spacing: 8) {
                ForEach(CloudStreamRepoLogic.actions(for: ext), id: \.self) { action in
                    switch action {
                    case .install:
                        Button("Install") { start(.install) }.buttonStyle(.borderedProminent)
                    case .update:
                        Button("Update") { start(.update) }.buttonStyle(.borderedProminent)
                    case .remove:
                        Button("Remove", role: .destructive) { start(.remove) }.buttonStyle(.bordered)
                    }
                }
            }
            .controlSize(.small)
        }
    }

    private func restart(_ action: CloudStreamRepoLogic.Action) {
        app.yorinServer.restartAndStart(action, serverID: serverID, repoUrl: repoUrl, extension: ext)
    }

    private func start(_ action: CloudStreamRepoLogic.Action) {
        let hub = app.yorinServer
        hub.dismissFailure(serverID, ext.internalName)
        hub.start(action, serverID: serverID, repoUrl: repoUrl, extension: ext)
    }
}

/// A CloudStream repository in Browse: its extensions, installed and available, with Install, Update and Remove on
/// each row. Runs on whichever Yorin server hosts the repository (this iPhone's engine when it has it); the menu
/// opens that server's page, where the repositories are managed.
struct CloudStreamRepoPage: View {
    let serverID: Int64
    let url: String

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var failure: String?
    @State private var loadedOnce = false
    @State private var removing: CloudStreamRepoTarget?
    @Environment(\.dismiss) private var dismiss

    private var record: YorinServerRecord? {
        app.yorinServer.server(hostingRepo: url) ?? app.yorinServer.server(serverID)
    }

    private var repo: YorinServerRepo? {
        record.flatMap { rec in
            app.yorinServer.repoCache[rec.serverID]?.first {
                CloudStreamRepoLogic.key($0.url) == CloudStreamRepoLogic.key(url)
            }
        }
    }

    var body: some View {
        let hub = app.yorinServer
        let connected = record?.parsedState == .connected
        List {
            if let record, !connected {
                stateSection(record, checking: hub.checking.contains(record.serverID))
            }
            if let failure {
                Section {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").font(.footnote)
                        .foregroundStyle(.orange)
                }
                .themedRows()
            }
            if let record, let repo {
                let ordered = CloudStreamRepoLogic.ordered(repo.extensions)
                let installed = ordered.filter(\.isInstalled)
                let available = ordered.filter { !$0.isInstalled }
                if !installed.isEmpty {
                    Section {
                        ForEach(installed) { ext in
                            CloudStreamExtensionRow(serverID: record.serverID, repoUrl: repo.url, ext: ext)
                        }
                    } header: {
                        Text("Installed").textCase(nil)
                    }
                    .themedRows()
                }
                Section {
                    ForEach(available) { ext in
                        CloudStreamExtensionRow(serverID: record.serverID, repoUrl: repo.url, ext: ext)
                    }
                } header: {
                    header(repo, record: record)
                } footer: {
                    Text(record.isOnThisIPhone
                        ? "Extensions run on this iPhone (beta). Installing can take up to a minute."
                        : "Extensions run on \(record.name).")
                }
                .themedRows()
            } else if loadedOnce, connected {
                Text("This repository isn't on the server any more. Add it again from Browse.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .themedBackground()
        .overlay {
            if repo == nil, !loadedOnce || record.map({ hub.checking.contains($0.serverID) }) == true {
                ProgressView()
            }
        }
        .navigationTitle(repo?.name ?? "CloudStream repository")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let record {
                        Button("Yorin server page", systemImage: "server.rack") {
                            navigate(.yorinServer(id: record.serverID))
                        }
                    }
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                    if let record {
                        Button("Remove repository", systemImage: "trash", role: .destructive) {
                            removing = CloudStreamRepoTarget(
                                serverID: record.serverID, url: repo?.url ?? url, name: repo?.name ?? "this repository"
                            )
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .cloudStreamRepoRemoval($removing) { dismiss() }
        .safeAreaInset(edge: .bottom) { noticeBanner }
        .accessibilityIdentifier("cloudstream.repo")
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice = app.yorinServer.notice {
            HStack(spacing: 10) {
                Image(systemName: notice.action == .remove ? "trash.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(notice.action == .remove ? Color.secondary : Color.green)
                Text(notice.text).font(.subheadline).lineLimit(2)
                Spacer(minLength: 4)
                if let key = notice.addonKey, notice.action == .install {
                    Button("Open") {
                        app.yorinServer.clearNotice()
                        navigate(.stremioAddonBrowse(key: key))
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: notice.id) {
                try? await Task.sleep(for: .seconds(7))
                if app.yorinServer.notice?.id == notice.id {
                    app.yorinServer.clearNotice()
                }
            }
            .accessibilityIdentifier("cloudstream.notice")
        }
    }

    private func header(_ repo: YorinServerRepo, record: YorinServerRecord) -> some View {
        HStack(spacing: 6) {
            SourceKindBadge(text: "CLOUDSTREAM")
            let installed = repo.extensions.count(where: \.isInstalled)
            Text("\(repo.extensionCount) extensions · \(installed) installed")
                .font(.caption)
                .textCase(nil)
        }
    }

    private func stateSection(_ record: YorinServerRecord, checking: Bool) -> some View {
        let text = CloudStreamRepoLogic.stateLine(
            isOnThisIPhone: record.isOnThisIPhone, isConnected: false, isChecking: checking
        ) ?? ""
        return Section {
            HStack(spacing: 10) {
                if checking {
                    ProgressView()
                } else {
                    Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                }
                Text(text).font(.subheadline)
                Spacer(minLength: 4)
                if !checking {
                    Button("Try again") { Task { await load() } }.font(.subheadline.weight(.semibold))
                }
            }
        }
        .themedRows()
    }

    private func load() async {
        guard let record else { loadedOnce = true; return }
        await app.yorinServer.refresh(record.serverID)
        if let now = app.yorinServer.server(record.serverID), now.parsedState == .connected {
            do {
                _ = try await app.yorinServer.repos(now)
                failure = nil
            } catch {
                failure = app.yorinServer.describe(error, server: now).text
            }
        }
        loadedOnce = true
    }
}

/// A repository about to be removed, for the confirmation.
struct CloudStreamRepoTarget: Identifiable, Equatable {
    let serverID: Int64
    let url: String
    let name: String

    var id: String {
        "\(serverID)|\(url)"
    }
}

private struct CloudStreamRepoRemoval: ViewModifier {
    @Binding var target: CloudStreamRepoTarget?
    let onRemoved: () -> Void
    @Environment(AppModel.self) private var app
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Remove \(target?.name ?? "repository")?",
                isPresented: Binding { target != nil } set: {
                    if !$0 {
                        target = nil
                    }
                },
                titleVisibility: .visible,
                presenting: target
            ) { item in
                Button("Remove repository", role: .destructive) {
                    Task {
                        do {
                            try await app.yorinServer.removeRepo(serverID: item.serverID, url: item.url)
                            onRemoved()
                        } catch {
                            failure = error.localizedDescription
                        }
                    }
                }
            } message: { _ in
                Text("Its installed extensions are removed too, and so are their sources in Browse.")
            }
            .alert(
                "Couldn't remove the repository",
                isPresented: Binding { failure != nil } set: {
                    if !$0 {
                        failure = nil
                    }
                }
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }
}

extension View {
    /// Asks before removing a CloudStream repository from its server (Remove repository, destructive).
    func cloudStreamRepoRemoval(
        _ target: Binding<CloudStreamRepoTarget?>,
        onRemoved: @escaping () -> Void = {}
    ) -> some View {
        modifier(CloudStreamRepoRemoval(target: target, onRemoved: onRemoved))
    }
}
