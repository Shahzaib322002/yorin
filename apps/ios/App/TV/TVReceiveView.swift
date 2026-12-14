import SwiftUI

/// "Receive from iPhone": the TV side of the iPhone's Settings › Send to TV. It shows the transfer code
/// (`yorin-transfer://`, as Android TV's) and waits for the phone's one sealed POST over the local network.
struct TVReceiveView: View {
    @Environment(TVModel.self) private var model
    let close: () -> Void

    var body: some View {
        VStack(spacing: 28) {
            Text("Receive from iPhone").font(.largeTitle.bold())
            switch model.transfer.state {
            case .idle, .starting:
                ProgressView().frame(height: 360)
            case let .waiting(invite, host, port, expiresAt):
                Text(
                    "On your iPhone: Yorin › Settings › Send to TV, then scan this code. Both must be on the same network."
                )
                .font(.title3).foregroundStyle(TVTheme.secondary).multilineTextAlignment(.center)
                TVQRCode(text: invite).frame(width: 360, height: 360)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, Int(expiresAt.timeIntervalSince(context.date)))
                    Text("\(host):\(port) · expires in \(left / 60):\(String(format: "%02d", left % 60))")
                        .font(.callout.monospacedDigit()).foregroundStyle(TVTheme.secondary)
                }
            case .importing:
                ProgressView("Importing…").frame(height: 360)
            case let .done(summary):
                Label("Received from \(summary.device)", systemImage: "checkmark.circle.fill").font(.title2)
                Text("\(summary.library) titles merged into the library.").font(.title3)
                ForEach(summary.lines, id: \.self) { line in
                    Text(line).font(.callout).foregroundStyle(TVTheme.secondary)
                }
            case let .failed(text):
                Text(text).font(.title3).foregroundStyle(TVTheme.secondary).frame(height: 160)
                Button("Show a new code") { Task { await model.transfer.start(model: model) } }
            }
            Button(isDone ? "Done" : "Cancel") {
                model.transfer.stop()
                if isDone {
                    model.setupDone = true
                }
                close()
            }
        }
        .padding(TVTheme.margin)
        .task { await model.transfer.start(model: model) }
        .onDisappear { model.transfer.stop() }
    }

    private var isDone: Bool {
        if case .done = model.transfer.state {
            return true
        }
        return false
    }
}
