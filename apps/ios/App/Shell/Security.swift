import LocalAuthentication
import SwiftUI

/// J2K's app lock and secure screen (`SecureActivityDelegate`): Face ID, Touch ID or passcode on
/// launch and after the chosen time away, and hidden contents in the app switcher.
struct SecurityGate: ViewModifier {
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.scenePhase) private var scenePhase
    @State private var locked = false
    @State private var backgroundedAt: Date?
    @State private var checkedLaunch = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if locked {
                    LockScreen(unlock: unlock)
                } else if hidesContent {
                    PrivacyCover()
                }
            }
            .onAppear {
                guard !checkedLaunch else { return }
                checkedLaunch = true
                locked = preferences.useBiometrics
                if locked {
                    unlock()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    backgroundedAt = Date()
                case .active:
                    if Self.shouldLock(
                        enabled: preferences.useBiometrics,
                        lockAfterMinutes: preferences.lockAfter,
                        awaySince: backgroundedAt
                    ) {
                        locked = true
                        unlock()
                    }
                    backgroundedAt = nil
                default:
                    break
                }
            }
    }

    private var hidesContent: Bool {
        guard scenePhase != .active else { return false }
        switch preferences.secureScreen {
        case .always: return true
        case .incognito: return preferences.incognitoMode
        case .never: return false
        }
    }

    private func unlock() {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No passcode on the device: nothing to unlock with, so do not lock the user out.
            locked = false
            return
        }
        Task { @MainActor in
            let success = await (try? context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Unlock \(Brand.name)"
            )) ?? false
            if success {
                locked = false
            }
        }
    }

    /// J2K's rule: lock after `lockAfterMinutes` away (0 = every time, -1 = only on launch).
    static func shouldLock(enabled: Bool, lockAfterMinutes: Int, awaySince: Date?, now: Date = Date()) -> Bool {
        guard enabled, let awaySince, lockAfterMinutes >= 0 else { return false }
        return now.timeIntervalSince(awaySince) >= Double(lockAfterMinutes * 60)
    }
}

private struct LockScreen: View {
    let unlock: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.fill").font(.system(size: 48)).foregroundStyle(palette.primary)
            Text("\(Brand.name) is locked").font(.title3.weight(.semibold))
            Button("Unlock", action: unlock).buttonStyle(.borderedProminent).tint(palette.primary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.background.ignoresSafeArea())
    }
}

private struct PrivacyCover: View {
    @Environment(\.palette) private var palette

    var body: some View {
        Image(systemName: "books.vertical.fill")
            .font(.system(size: 56))
            .foregroundStyle(palette.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.background.ignoresSafeArea())
    }
}

extension View {
    func securityGate() -> some View {
        modifier(SecurityGate())
    }
}
