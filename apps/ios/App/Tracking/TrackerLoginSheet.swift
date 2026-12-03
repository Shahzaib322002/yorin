import SwiftUI

/// The username and password form for Kitsu and MangaUpdates, as J2K's `TrackLoginDialog`.
/// The password goes only to the tracker; Kitsu keeps a token and MangaUpdates a session.
struct TrackerLoginSheet: View {
    let tracker: TrackerID

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?
    @FocusState private var focused: Field?

    private enum Field {
        case username, password
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        TrackerLogo(tracker: tracker, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tracker.name).font(.headline)
                            Text(caption).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    TextField(usernameLabel, text: $username)
                        .textContentType(.username)
                        .keyboardType(tracker == .kitsu ? .emailAddress : .default)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focused = .password }
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($focused, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(logIn)
                } footer: {
                    if let link = signUpURL {
                        Link("No account? Sign up on \(tracker.name)", destination: link)
                    }
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Log in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Log in", action: logIn)
                            .disabled(username.isEmpty || password.isEmpty)
                    }
                }
            }
            .interactiveDismissDisabled(working)
            .onAppear { focused = .username }
        }
    }

    private var usernameLabel: String {
        tracker == .kitsu ? "Email" : "Username"
    }

    private var caption: String {
        tracker == .kitsu ? "Log in with your Kitsu email and password." : "Log in with your MangaUpdates account."
    }

    private var signUpURL: URL? {
        switch tracker {
        case .kitsu: URL(string: "https://kitsu.app/")
        case .mangaUpdates: URL(string: "https://www.mangaupdates.com/register.html")
        default: nil
        }
    }

    private func logIn() {
        guard !working, !username.isEmpty, !password.isEmpty else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await app.tracking.logIn(tracker, username: username, password: password)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
