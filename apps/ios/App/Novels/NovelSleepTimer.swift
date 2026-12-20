import Foundation
import Observation

/// The read-aloud sleep timer: stops the voice after some minutes, or when the chapter ends.
@MainActor
@Observable
final class NovelSleepTimer {
    enum Option: Hashable {
        case minutes(Int)
        case endOfChapter
    }

    static let choices: [Option] = [.minutes(10), .minutes(20), .minutes(30), .minutes(60), .endOfChapter]

    private(set) var option: Option?
    @ObservationIgnored var onFire: (() -> Void)?
    @ObservationIgnored private var task: Task<Void, Never>?

    static func title(_ option: Option) -> LocalizedStringResource {
        switch option {
        case let .minutes(minutes): "\(minutes) minutes"
        case .endOfChapter: "End of chapter"
        }
    }

    func set(_ option: Option?) {
        task?.cancel()
        self.option = option
        guard case let .minutes(minutes)? = option else { return }
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled, let self else { return }
            fire()
        }
    }

    /// The chapter's last sentence was read: true when the timer says stop here.
    func chapterFinished() -> Bool {
        guard option == .endOfChapter else { return false }
        fire()
        return true
    }

    private func fire() {
        task?.cancel()
        option = nil
        onFire?()
    }
}
