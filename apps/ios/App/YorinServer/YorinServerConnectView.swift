import SwiftUI
import VisionKit

/// Sources › Connect a Yorin server: found on the network, scan the QR code, or type the address and access key.
struct YorinServerConnectView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.navigate) private var navigate
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var key = ""
    @State private var discovery = YorinServerDiscovery()
    @State private var scanning = false
    @State private var working = false
    @State private var message: String?
    @State private var details: [String: FoundDetail] = [:]
    @FocusState private var focus: Field?

    /// A found server resolved to an address, with the engines its `yorin.json` lists.
    private struct FoundDetail {
        let url: String
        let line: String
    }

    private enum Field {
        case address, key
    }

    private var accent: Color {
        palette.readableAccent(on: palette.background)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("A Yorin server runs Mihon and CloudStream extensions for this phone. Its sources and add-ons "
                    + "appear here like any other.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                nearby
                scanRow
                SourcesSectionLabel("OR ENTER ITS ADDRESS")
                fields
                connectButton
                if let message {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 22)
                        .padding(.top, 12)
                        .accessibilityIdentifier("yorinServer.connect.message")
                }
                Text("Turn it on in Yorin on your computer: Settings › Yorin server › Share on my network. Your "
                    + "phone and the computer need the same Wi-Fi.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 22)
                    .padding(.top, 14)
                    .padding(.bottom, 30)
            }
        }
        .themedBackground()
        .navigationTitle("Connect a Yorin server")
        .navigationBarTitleDisplayMode(.large)
        .onAppear { discovery.start() }
        .onDisappear { discovery.stop() }
        .task(id: discovery.found) { await resolveFound() }
        .sheet(isPresented: $scanning) { scanner }
        .accessibilityIdentifier("yorinServer.connect")
        #if DEBUG
            .task {
                // `-yorin-server-link <yorin://server?...>`: a pasted link, for the simulator check.
                let arguments = ProcessInfo.processInfo.arguments
                guard let index = arguments.firstIndex(of: "-yorin-server-link"), arguments.indices.contains(index + 1)
                else { return }
                address = arguments[index + 1]
                await connect()
            }
        #endif
    }

    // MARK: Pieces

    private var nearby: some View {
        VStack(alignment: .leading, spacing: 0) {
            SourcesSectionLabel("FOUND ON YOUR NETWORK") {
                if discovery.searching {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Searching…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !discovery.found.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(discovery.found.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            SourcesDivider()
                        }
                        Button { use(item) } label: {
                            row(icon: "server.rack", title: item.name, subtitle: details[item.id]?.line ?? "Looking…")
                        }
                        .buttonStyle(.plain)
                    }
                }
                .sourcesCard()
                .padding(.horizontal, 16)
                .accessibilityIdentifier("yorinServer.connect.found")
            }
        }
    }

    private var scanRow: some View {
        Button {
            scanning = true
        } label: {
            row(
                icon: "qrcode.viewfinder",
                title: "Scan QR code",
                subtitle: "From Settings › Yorin server on your computer"
            )
        }
        .buttonStyle(.plain)
        .sourcesCard()
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .accessibilityIdentifier("yorinServer.connect.scan")
    }

    private func row(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 40, height: 40)
                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Address").font(.footnote).foregroundStyle(.secondary)
            TextField("http://192.168.1.20:4610", text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .focused($focus, equals: .address)
                .submitLabel(.next)
                .onSubmit { focus = .key }
                .fieldBox()
                .accessibilityIdentifier("yorinServer.connect.address")
            Text("Access key").font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
            SecureField("Shown under the QR code", text: $key)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .key)
                .submitLabel(.go)
                .onSubmit { Task { await connect() } }
                .fieldBox()
                .accessibilityIdentifier("yorinServer.connect.key")
        }
        .padding(14)
        .sourcesCard()
        .padding(.horizontal, 16)
    }

    private var connectButton: some View {
        Button {
            Task { await connect() }
        } label: {
            ZStack {
                if working {
                    ProgressView().tint(.white)
                } else {
                    Text("Connect").font(.body.weight(.semibold))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(accent, in: Capsule())
        }
        .disabled(working)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .accessibilityIdentifier("yorinServer.connect.button")
    }

    private var scanner: some View {
        NavigationStack {
            Group {
                if DataScannerViewController.isSupported, DataScannerViewController.isAvailable {
                    QRScanner { text in
                        scanning = false
                        address = text
                        Task { await connect() }
                    }
                } else {
                    ContentUnavailableView(
                        "Camera not available", systemImage: "camera",
                        description: Text("Paste the server's link into Address instead.")
                    )
                }
            }
            .navigationTitle("Scan QR code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanning = false } } }
        }
    }

    // MARK: Actions

    /// Finds each server's address and asks it what it runs: "192.168.1.20 · Mihon, CloudStream".
    private func resolveFound() async {
        for item in discovery.found where details[item.id] == nil {
            guard let url = await YorinServerDiscovery.address(of: item.endpoint) else {
                details[item.id] = FoundDetail(url: "", line: "Couldn't find its address")
                continue
            }
            let host = URL(string: url)?.host ?? url
            let labels = await app.yorinServer.info(baseUrl: url)?.engineLabels ?? []
            details[item.id] = FoundDetail(
                url: url,
                line: ([host] + (labels.isEmpty ? [] : [labels.joined(separator: ", ")]))
                    .joined(separator: " · ")
            )
        }
    }

    private func use(_ item: YorinServerDiscovery.Found) {
        message = nil
        if let url = details[item.id]?.url, !url.isEmpty {
            address = url
            focus = .key
        } else {
            message = "Couldn't find \(item.name)'s address. Type it in below."
        }
    }

    private func connect() async {
        guard !working else { return }
        message = nil
        switch YorinServerHub.pairing(address: address, key: key) {
        case let .failure(error):
            message = error.localizedDescription
            if error == .state(.needsToken) {
                focus = .key
            }
        case let .success(pairing):
            working = true
            defer { working = false }
            do {
                let record = try await app.yorinServer.connect(
                    baseUrl: pairing.baseUrl, token: pairing.token, remoteID: pairing.remoteID
                )
                dismiss()
                try? await Task.sleep(for: .milliseconds(400))
                navigate(.yorinServer(id: record.serverID))
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

private extension View {
    /// The inset field of the Connect card.
    func fieldBox() -> some View {
        padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
