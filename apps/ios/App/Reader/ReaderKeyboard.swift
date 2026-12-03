import SwiftUI
import UIKit

/// What a key does in the reader.
enum ReaderKeyAction: Equatable {
    /// On (1) or back (-1) a page in reading order; the long strip scrolls instead.
    case step(Int)
    /// The next (1) or previous (-1) chapter.
    case chapter(Int)
    case close

    /// The action for a key: the arrow keys the way they point on screen, Space and Page Down on,
    /// Shift-Space and Page Up back, ] and [ the next and previous chapter, Escape closes.
    static func action(for input: String, shift: Bool = false, rightToLeft: Bool) -> ReaderKeyAction? {
        switch input {
        case UIKeyCommand.inputUpArrow, UIKeyCommand.inputPageUp: .step(-1)
        case UIKeyCommand.inputDownArrow, UIKeyCommand.inputPageDown: .step(1)
        case " ": .step(shift ? -1 : 1)
        case UIKeyCommand.inputLeftArrow: .step(rightToLeft ? 1 : -1)
        case UIKeyCommand.inputRightArrow: .step(rightToLeft ? -1 : 1)
        case "]": .chapter(1)
        case "[": .chapter(-1)
        case UIKeyCommand.inputEscape: .close
        default: nil
        }
    }
}

/// Hardware keyboard control of the reader (iPad, or a keyboard on a phone): the arrow keys turn
/// pages the way they point on screen, Space, Page Up and Page Down go on or back in reading
/// order (scrolling the long strip), [ and ] go to the previous and next chapter, and Escape
/// closes the reader.
///
/// UIKit key commands on a first responder rather than SwiftUI shortcuts: the page controller's
/// scroll views would otherwise take the plain arrow keys for themselves.
private struct ReaderKeyCommands: UIViewRepresentable {
    let rightToLeft: Bool
    let step: (Int) -> Void
    let chapter: (Int) -> Void
    let close: () -> Void

    func makeUIView(context _: Context) -> KeyCommandView {
        KeyCommandView()
    }

    func updateUIView(_ view: KeyCommandView, context _: Context) {
        view.handle = { [rightToLeft, step, chapter, close] key, shift in
            switch ReaderKeyAction.action(for: key, shift: shift, rightToLeft: rightToLeft) {
            case let .step(by): step(by)
            case let .chapter(by): chapter(by)
            case .close: close()
            case nil: break
            }
        }
        if view.window != nil, !view.isFirstResponder {
            view.becomeFirstResponder()
        }
    }
}

/// An invisible view that takes the keyboard while the reader is shown.
final class KeyCommandView: UIView {
    var handle: (String, Bool) -> Void = { _, _ in }

    override var canBecomeFirstResponder: Bool {
        true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            becomeFirstResponder()
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        [
            command(UIKeyCommand.inputLeftArrow, "Page on the left"),
            command(UIKeyCommand.inputRightArrow, "Page on the right"),
            command(UIKeyCommand.inputUpArrow, "Previous page"),
            command(UIKeyCommand.inputDownArrow, "Next page"),
            command(UIKeyCommand.inputPageUp, "Previous page"),
            command(UIKeyCommand.inputPageDown, "Next page"),
            command(" ", "Next page"),
            command(" ", "Previous page", modifiers: .shift),
            command("]", "Next chapter"),
            command("[", "Previous chapter"),
            command(UIKeyCommand.inputEscape, "Close reader"),
        ]
    }

    private func command(_ input: String, _ title: String, modifiers: UIKeyModifierFlags = []) -> UIKeyCommand {
        let command = UIKeyCommand(title: title, action: #selector(pressed(_:)), input: input, modifierFlags: modifiers)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    /// Escape, when the system does not hand it over as a key command.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.key?.keyCode == .keyboardEscape }) {
            handle(UIKeyCommand.inputEscape, false)
            return
        }
        super.pressesBegan(presses, with: event)
    }

    @objc private func pressed(_ command: UIKeyCommand) {
        guard let input = command.input else { return }
        handle(input, command.modifierFlags.contains(.shift))
    }
}

extension View {
    func readerKeyCommands(
        rightToLeft: Bool,
        step: @escaping (Int) -> Void,
        chapter: @escaping (Int) -> Void,
        close: @escaping () -> Void
    ) -> some View {
        background {
            ReaderKeyCommands(rightToLeft: rightToLeft, step: step, chapter: chapter, close: close)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }
}
