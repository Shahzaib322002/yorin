import SwiftUI
import UIKit

/// "Open in another app" for a book file Yorin does not read itself: the system's "Open in…" menu of the apps that
/// accept the file, or the share sheet when none does.
@MainActor
enum OpenInAnotherApp {
    private static var retained: UIDocumentInteractionController?

    static func open(_ file: URL) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
            let root = scene.keyWindow?.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController {
            top = presented
        }
        let anchor = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        let controller = UIDocumentInteractionController(url: file)
        retained = controller
        if controller.presentOpenInMenu(from: anchor, in: top.view, animated: true) {
            return
        }
        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = top.view
        share.popoverPresentationController?.sourceRect = anchor
        top.present(share, animated: true)
    }
}
