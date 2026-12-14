import MangaData
import SwiftUI

/// Adds a book server, or edits one (its address, name and sign-in), after checking that its start page is a
/// catalog the details can open. The password stays in the Keychain.
struct BookServerSheet: View {
    var editing: BookServer?
    var saved: () -> Void = {}

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var preset: BookServer.Preset
    @State private var name: String
    @State private var address: String
    @State private var user: String
    @State private var secret = ""
    @State private var checking = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field {
        case name, address, user, secret
    }

    /// `initialAddress` fills the address of a new server (the Sources page's Add sheet found an OPDS link).
    init(
        editing: BookServer? = nil,
        saved: @escaping () -> Void = {},
        initialAddress: String = "",
        initialPreset: BookServer.Preset? = nil,
        initialName: String = "",
        initialUser: String = ""
    ) {
        self.editing = editing
        self.saved = saved
        _preset = State(initialValue: editing?
            .preset ?? initialPreset ?? (initialAddress.isEmpty ? .calibreWeb : .other))
        _name = State(initialValue: editing?.name ?? initialName)
        _address = State(initialValue: editing?.address ?? initialAddress)
        _user = State(initialValue: editing?.userName ?? initialUser)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if editing == nil {
                        Picker("Kind", selection: $preset) {
                            ForEach(BookServer.Preset.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .frame(minHeight: 44)
                    }
                    Text(preset.help).font(.subheadline).foregroundStyle(.secondary)
                    textField("Name (optional)", text: $name, field: .name)
                    if preset.needsAddress {
                        textField(preset.addressPrompt, text: $address, field: .address)
                            .keyboardType(.URL)
                    }
                    if preset.hasUser {
                        textField(preset.userLabel, text: $user, field: .user)
                            .textContentType(preset == .standardEbooks ? .emailAddress : .username)
                    }
                    if let label = preset.secretLabel {
                        SecureField(editing == nil ? label : "\(label) (leave empty to keep it)", text: $secret)
                            .textContentType(preset == .kavita ? .none : .password)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .secret)
                            .submitLabel(.go)
                            .onSubmit { Task { await save() } }
                            .padding(.vertical, 8)
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    Button {
                        Task { await save() }
                    } label: {
                        Group {
                            if checking {
                                ProgressView()
                            } else {
                                Text(editing == nil ? "Add server" : "Save").font(.body.weight(.semibold))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Color.novelsAccent)
                    .foregroundStyle(Color.novelsOnAccent)
                    .disabled(checking || !canSave)
                    if let editing {
                        Button("Remove server", role: .destructive) {
                            app.novels.servers.remove(editing)
                            saved()
                            dismiss()
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    Text(
                        "Yorin talks only to this server. The password stays in the Keychain, not in a backup."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .themedBackground()
            .navigationTitle(editing == nil ? "Add book server" : "Edit server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { focus = editing == nil ? .address : .secret }
        }
        .presentationDetents([.medium, .large])
        .formSheetSizing()
    }

    private func textField(_ title: String, text: Binding<String>, field: Field) -> some View {
        TextField(title, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focus, equals: field)
            .submitLabel(.next)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
    }

    private var canSave: Bool {
        if preset.needsAddress, BookServer.normalizedAddress(address) == nil {
            return false
        }
        if preset == .kavita, secret.isEmpty, editing?.preset != .kavita {
            return false
        }
        return true
    }

    private func save() async {
        guard canSave, !checking else { return }
        error = nil
        let normalized = preset.needsAddress
            ? BookServer.normalizedAddress(address) ?? "" : BookServer.standardEbooksStart
        let trimmedUser = preset.hasUser ? user.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        var password = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if password.isEmpty, let editing, editing.preset == preset {
            password = app.novels.servers.secret(of: editing)
        }
        if preset == .standardEbooks {
            password = ""
        }
        checking = true
        defer { checking = false }
        let client = BookCatalogClient(
            startURL: BookServer.startURL(preset: preset, address: normalized, secret: password),
            user: trimmedUser,
            password: preset == .kavita ? "" : password
        )
        do {
            _ = try await client.feed(client.startURL)
        } catch {
            self.error = Self.explain(BookCatalogError.from(error))
            return
        }
        app.novels.servers.save(
            preset: preset,
            name: name,
            address: normalized,
            user: trimmedUser,
            secret: password,
            replacing: editing
        )
        saved()
        dismiss()
    }

    private static func explain(_ error: BookCatalogError) -> String {
        switch error {
        case .unauthorized: "The server refused these details. Check the username and password (or the API key)."
        case .notACatalog: "That address is not an OPDS catalog. Check the address and the kind of server."
        default: error.localizedDescription
        }
    }
}
