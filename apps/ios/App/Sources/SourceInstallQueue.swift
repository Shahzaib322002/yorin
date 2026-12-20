import AixRuntime
import Foundation
import Observation

/// Installs many sources one after another, in the background: the Add sheet and the big-repo page hand it their
/// ticked sources and close, and every row shows its own progress. One queue for the app, so closing a sheet or
/// leaving the page does not stop the installs.
@MainActor
@Observable
final class SourceInstallQueue {
    static let shared = SourceInstallQueue()

    enum State: Equatable {
        case idle
        case queued
        case working
        case downloading(Double)
        case done
        case failed(String)

        var isActive: Bool {
            switch self {
            case .queued, .working, .downloading: true
            default: false
            }
        }
    }

    private(set) var states: [String: State] = [:]
    /// Grows with each finished install, so pages know to read the installed list again.
    private(set) var finished = 0
    /// The items of the current run, in order, for the "Installing" rows.
    private(set) var items: [AvailableItem] = []
    @ObservationIgnored private var waiting: [AvailableItem] = []
    @ObservationIgnored private var running = false

    func state(_ id: String) -> State {
        states[id] ?? .idle
    }

    /// Sources queued or being installed.
    var activeCount: Int {
        states.values.count(where: \.isActive)
    }

    var failures: [(id: String, message: String)] {
        states.compactMap { key, state in
            if case let .failed(message) = state {
                (key, message)
            } else {
                nil
            }
        }
    }

    /// Queues the sources that are runnable here, not installed (or with an update) and not already queued.
    func enqueue(_ list: [AvailableItem], app: AppModel) {
        let fresh = list.filter { item in
            guard item.runnable, !state(item.id).isActive else { return false }
            return !item.installed || item.hasUpdate
        }
        guard !fresh.isEmpty else { return }
        if !running {
            items = []
        }
        for item in fresh {
            states[item.id] = .queued
            items.append(item)
        }
        waiting.append(contentsOf: fresh)
        guard !running else { return }
        running = true
        Task { await drain(app: app) }
    }

    func dismissFailures() {
        states = states.filter {
            if case .failed = $0.value {
                false
            } else {
                true
            }
        }
    }

    private func drain(app: AppModel) async {
        while !waiting.isEmpty {
            let item = waiting.removeFirst()
            states[item.id] = .working
            do {
                try await install(item, app: app)
                states[item.id] = .done
            } catch {
                states[item.id] = .failed("\(item.name): \(error.localizedDescription)")
            }
            finished += 1
        }
        await app.refreshSources()
        await app.media.refresh()
        await app.novels.refresh()
        finished += 1
        running = false
        Haptics.play(failures.isEmpty ? .success : .failure)
    }

    private func install(_ item: AvailableItem, app: AppModel) async throws {
        #if DEBUG
            // `-repo-fail-install`: every install fails with an HTTP 404, to review the inline error state.
            if ProcessInfo.processInfo.arguments.contains("-repo-fail-install") {
                throw NSError(
                    domain: "Install",
                    code: 404,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP 404: the extension file was not found on the server."]
                )
            }
        #endif
        switch item.origin {
        case let .manga(entry):
            switch entry.origin {
            case let .javaScript(info, repository):
                try await app.extensions.install(info, from: repository)
            case let .aidoku(aidokuEntry, list):
                let id = item.id
                states[id] = .downloading(0)
                try await app.aidoku.install(aidokuEntry, from: list) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading = states[id] else { return }
                        states[id] = .downloading(fraction)
                    }
                }
            }
        case let .local(entry, repository):
            guard let record = app.localExtensions.repository(repository) else { return }
            try await app.localExtensions.install(entry, from: record)
            await app.media.refresh()
        case let .media(entry):
            try await app.media.manager.install(entry)
        case let .novel(entry):
            _ = try await app.novels.manager.install(entry)
        case .provider:
            break
        }
    }
}
