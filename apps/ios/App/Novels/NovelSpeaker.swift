import AVFoundation
import Observation

/// A voice the picker lists.
struct NovelVoice: Equatable {
    var id: String
    var name: String
    var language: String
}

/// One sentence the reader sent (`ttsSentences`): its id is an index in the chapter and goes back in `highlight`.
struct NovelSentence: Equatable {
    var id: Int
    var text: String
}

/// Read aloud with AVSpeechSynthesizer (docs/NOVELS_PLAN.md, "Reader customisation"): speaks the sentences from the
/// visible one, tells the host which one has started so the reader highlights it, and keeps a few utterances queued
/// instead of the whole chapter. The audio session is spoken audio, so it keeps going with the screen off (the app
/// already has the audio background mode).
@MainActor
@Observable
final class NovelSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    enum State { case idle, playing, paused }

    private(set) var state = State.idle
    /// The sentence being read (the mini player shows it).
    private(set) var current: NovelSentence?
    /// True from the tap on Read aloud until the chapter's sentences arrive.
    private(set) var waitingForSentences = false

    /// 0.5…2.0, as `ttsRate`.
    var rate = 1.0
    /// An `AVSpeechSynthesisVoice` identifier; empty is the system voice.
    var voiceID = ""
    @ObservationIgnored var onHighlight: ((Int?) -> Void)?
    @ObservationIgnored var onChapterFinished: (() -> Void)?

    var active: Bool {
        state != .idle
    }

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var sentences: [NovelSentence] = []
    @ObservationIgnored private var nextToQueue = 0
    @ObservationIgnored private var queued: [ObjectIdentifier: Int] = [:]
    @ObservationIgnored private nonisolated(unsafe) var interruption: (any NSObjectProtocol)?

    private static let queueDepth = 3

    override init() {
        super.init()
        synthesizer.delegate = self
        interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                == AVAudioSession.InterruptionType.began.rawValue
            if began {
                Task { @MainActor in self?.pause() }
            }
        }
    }

    deinit {
        if let interruption {
            NotificationCenter.default.removeObserver(interruption)
        }
    }

    /// Speech rate for `ttsRate`: 1.0 is the system's default pace, 2.0 is clearly faster but still clear.
    static func utteranceRate(for rate: Double) -> Float {
        let clamped = min(max(rate, 0.5), 2)
        let value = clamped <= 1 ? AVSpeechUtteranceDefaultSpeechRate * Float(clamped)
            : AVSpeechUtteranceDefaultSpeechRate + Float(clamped - 1) * 0.25
        return min(max(value, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
    }

    /// The voices worth listing: the user's languages first, then the rest of the same language family.
    static func voices() -> [NovelVoice] {
        let preferred = Set(Locale.preferredLanguages.compactMap {
            Locale(identifier: $0).language.languageCode?.identifier
        })
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { voice in
                preferred.isEmpty || preferred.contains(String(voice.language.prefix(2)))
            }
            .map { NovelVoice(id: $0.identifier, name: $0.name, language: $0.language) }
            .sorted { ($0.language, $0.name) < ($1.language, $1.name) }
    }

    // MARK: Control

    /// The user asked for Read aloud: the host now requests the sentences.
    func begin() {
        guard state == .idle else { return }
        activateSession()
        state = .playing
        waitingForSentences = true
    }

    /// The reader sent the chapter's sentences; speak from `start`.
    func load(_ list: [NovelSentence], start: Int) {
        guard state != .idle else { return }
        cancelQueue()
        sentences = list
        waitingForSentences = false
        guard !list.isEmpty else {
            finishChapter()
            return
        }
        nextToQueue = min(max(start, 0), list.count - 1)
        if state == .playing {
            pump()
        }
    }

    /// A different chapter opens: drop what was queued; its sentences are asked for once it is open.
    func chapterChanged() {
        guard state != .idle else { return }
        cancelQueue()
        sentences = []
        current = nil
        waitingForSentences = true
        onHighlight?(nil)
    }

    func pause() {
        guard state == .playing else { return }
        synthesizer.pauseSpeaking(at: .word)
        state = .paused
    }

    func resume() {
        guard state == .paused else { return }
        if synthesizer.isPaused {
            synthesizer.continueSpeaking()
        } else {
            pump()
        }
        state = .playing
    }

    func togglePause() {
        if state == .playing {
            pause()
        } else {
            resume()
        }
    }

    func stop() {
        guard state != .idle || !queued.isEmpty else { return }
        cancelQueue()
        sentences = []
        current = nil
        waitingForSentences = false
        state = .idle
        onHighlight?(nil)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Voice or speed changed: carry on from the sentence being read with the new one.
    func restartFromCurrent() {
        guard state != .idle, let current, let index = sentences.firstIndex(where: { $0.id == current.id }) else {
            return
        }
        cancelQueue()
        nextToQueue = index
        if state == .playing {
            pump()
        }
    }

    /// The previous (`-1`) or next (`1`) sentence.
    func skip(_ offset: Int) {
        guard state != .idle, let current, let index = sentences.firstIndex(where: { $0.id == current.id }) else {
            return
        }
        let target = min(max(index + offset, 0), sentences.count - 1)
        cancelQueue()
        nextToQueue = target
        if state == .playing {
            pump()
        } else {
            self.current = sentences[target]
            onHighlight?(sentences[target].id)
        }
    }

    // MARK: Queue

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
    }

    private func cancelQueue() {
        queued = [:]
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func pump() {
        while queued.count < Self.queueDepth, nextToQueue < sentences.count {
            let sentence = sentences[nextToQueue]
            let utterance = AVSpeechUtterance(string: sentence.text)
            utterance.rate = Self.utteranceRate(for: rate)
            if !voiceID.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: voiceID) {
                utterance.voice = voice
            }
            queued[ObjectIdentifier(utterance)] = nextToQueue
            nextToQueue += 1
            synthesizer.speak(utterance)
        }
    }

    private func finishChapter() {
        current = nil
        onHighlight?(nil)
        waitingForSentences = true
        onChapterFinished?()
    }

    // MARK: AVSpeechSynthesizerDelegate

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let index = queued[key], sentences.indices.contains(index) else { return }
            current = sentences[index]
            onHighlight?(sentences[index].id)
        }
    }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard queued.removeValue(forKey: key) != nil else { return }
            if nextToQueue < sentences.count {
                if state == .playing {
                    pump()
                }
            } else if queued.isEmpty, state != .idle {
                finishChapter()
            }
        }
    }
}
