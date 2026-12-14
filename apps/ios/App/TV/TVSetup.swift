import SwiftUI

enum TVSetupStep: String, Identifiable {
    case signIn, receive, trakt, simkl

    var id: String {
        rawValue
    }
}

extension View {
    /// Presents the sign-in and Receive from iPhone screens full screen.
    func tvSetupCovers(_ step: Binding<TVSetupStep?>) -> some View {
        fullScreenCover(item: step) { item in
            ZStack {
                TVTheme.background.ignoresSafeArea()
                switch item {
                case .signIn: TVSignInView { step.wrappedValue = nil }
                case .receive: TVReceiveView { step.wrappedValue = nil }
                case .trakt: TVDeviceLoginView(tracker: .trakt) { step.wrappedValue = nil }
                case .simkl: TVDeviceLoginView(tracker: .simkl) { step.wrappedValue = nil }
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}

/// First launch: both ways of getting data onto the TV are optional.
struct TVWelcomeView: View {
    @Binding var step: TVSetupStep?
    let finish: () -> Void

    var body: some View {
        VStack(spacing: 36) {
            Text("Yorin").font(.system(size: 90, weight: .bold)).foregroundStyle(TVTheme.accent)
            Text("Bring your library to the big screen").font(.title2).foregroundStyle(TVTheme.secondary)
            VStack(spacing: 20) {
                Button { step = .signIn } label: {
                    Label("Sign in with your phone", systemImage: "qrcode").frame(width: 560)
                }
                Button { step = .receive } label: {
                    Label("Receive from iPhone", systemImage: "iphone.and.arrow.forward").frame(width: 560)
                }
                Button(action: finish) {
                    Text("Skip").frame(width: 560)
                }
            }
            Text("Both are optional. Without an account, tvOS may clear the library when space runs low.")
                .font(.callout)
                .foregroundStyle(TVTheme.secondary)
        }
        .padding(TVTheme.margin)
    }
}
