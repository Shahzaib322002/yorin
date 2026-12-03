import MangaCore
import MangaData
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// What the edit sheet does to the cover when saved.
enum CoverChange: Equatable {
    case keep
    case set(Data)
    case reset
}

/// J2K's `EditMangaDialog`: the cover (from Photos or Files, or back to the source's), title,
/// author, artist, status, description and genres. Fields start at what the page shows; the
/// source's values show as placeholders, and "Reset to source" puts them back. Only what
/// differs from the source is stored, so refreshes keep the edits (see `MangaCustomInfo`).
struct EditMangaSheet: View {
    let manga: MangaRecord
    /// The manga as the source has it, without the edits.
    let source: MangaRecord
    let referer: String?
    let save: (MangaInfoEdit, CoverChange) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var title: String
    @State private var author: String
    @State private var artist: String
    @State private var description: String
    @State private var status: MangaStatus
    @State private var tags: [String]
    @State private var newTag = ""
    @State private var cover: CoverChange = .keep
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var error: String?
    @FocusState private var tagFieldFocused: Bool

    init(
        manga: MangaRecord,
        source: MangaRecord,
        referer: String?,
        save: @escaping (MangaInfoEdit, CoverChange) -> Void
    ) {
        self.manga = manga
        self.source = source
        self.referer = referer
        self.save = save
        _title = State(initialValue: manga.title)
        _author = State(initialValue: manga.author ?? "")
        _artist = State(initialValue: manga.artist ?? "")
        _description = State(initialValue: manga.description ?? "")
        _status = State(initialValue: MangaStatus(rawValue: manga.status) ?? .unknown)
        _tags = State(initialValue: manga.sManga.genres)
    }

    var body: some View {
        NavigationStack {
            List {
                Section { coverRow }
                    .themedRows()
                Section("Details") {
                    field("Title", text: $title, placeholder: source.title)
                    field("Author", text: $author, placeholder: source.author ?? "Unknown")
                    field("Artist", text: $artist, placeholder: source.artist ?? "Unknown")
                    Picker(selection: $status) {
                        ForEach(MangaStatus.allCases, id: \.self) { status in
                            Label(status.title, systemImage: status.systemImage).tag(status)
                        }
                    } label: {
                        Text("Status")
                    }
                    .pickerStyle(.menu)
                }
                .themedRows()
                Section("Description") {
                    TextField(
                        "Description",
                        text: $description,
                        prompt: Text(source.description ?? "No description"),
                        axis: .vertical
                    )
                    .lineLimit(3 ... 12)
                }
                .themedRows()
                Section("Genres") { genreEditor }
                    .themedRows()
                if differsFromSource {
                    Section {
                        Button("Reset to source info", systemImage: "arrow.counterclockwise", action: resetFields)
                    } footer: {
                        Text("Brings back the title, authors, status, description and genres from \(sourceLabel).")
                    }
                    .themedRows()
                }
            }
            .listStyle(.insetGrouped)
            .themedBackground()
            .navigationTitle("Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        addTag()
                        save(edit, cover)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { outcome in
                switch outcome {
                case let .success(url): importFile(url)
                case let .failure(failure): error = failure.localizedDescription
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task { await loadPhoto(item) }
            }
            .alert("Couldn't use that image", isPresented: Binding(
                get: { error != nil },
                set: {
                    if !$0 {
                        error = nil
                    }
                }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    // MARK: Cover

    private var coverRow: some View {
        HStack(alignment: .center, spacing: 16) {
            coverPreview
                .frame(width: 92)
                .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 8) {
                Text("Cover").font(.headline)
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Choose from Photos", systemImage: "photo.on.rectangle")
                }
                Button("Choose from Files", systemImage: "folder") { importing = true }
                if showsCustomCover {
                    Button("Reset cover", systemImage: "arrow.uturn.backward", role: .destructive) {
                        cover = CustomCovers.shared.hasCover(manga.id) ? .reset : .keep
                    }
                }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var coverPreview: some View {
        switch cover {
        case let .set(data):
            if let image = UIImage(data: data) {
                Color.clear
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .overlay { Image(uiImage: image).resizable().scaledToFill() }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        case .reset:
            CoverImage(url: manga.thumbnailURL, referer: referer, cornerRadius: 8)
        case .keep:
            CoverImage(url: manga.coverURL, referer: referer, cornerRadius: 8)
        }
    }

    /// Whether the preview shows a cover of the user's, which "Reset cover" undoes.
    private var showsCustomCover: Bool {
        switch cover {
        case .set: true
        case .reset: false
        case .keep: CustomCovers.shared.hasCover(manga.id)
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem) async {
        defer { photo = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            use(data)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            try use(Data(contentsOf: url))
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func use(_ data: Data) {
        guard UIImage(data: data) != nil else {
            error = CustomCovers.Failure.notAnImage.localizedDescription
            return
        }
        cover = .set(data)
    }

    // MARK: Fields

    private func field(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, text: text, prompt: Text(placeholder))
                .textInputAutocapitalization(.words)
        }
        .padding(.vertical, 2)
    }

    private var genreEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            if tags.isEmpty {
                Text("No genres").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ChipFlow(spacing: 6, maxRows: .max) {
                    ForEach(tags, id: \.self) { tag in
                        tagChip(tag)
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Add genre", text: $newTag)
                    .focused($tagFieldFocused)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .onSubmit {
                        addTag()
                        tagFieldFocused = true
                    }
                Button("Add", systemImage: "plus.circle.fill", action: addTag)
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .foregroundStyle(palette.primary)
                    .disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }

    private func tagChip(_ tag: String) -> some View {
        Button {
            withAnimation(.snappy) { tags.removeAll { $0 == tag } }
        } label: {
            HStack(spacing: 4) {
                Text(tag)
                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(palette.primary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(tag)")
    }

    /// Adds the typed genre (several when comma-separated), capitalised as J2K does, skipping
    /// ones already there.
    private func addTag() {
        let added = newTag.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
        withAnimation(.snappy) {
            for tag in added where !tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                tags.append(tag)
            }
        }
        newTag = ""
    }

    // MARK: Saving

    private var edit: MangaInfoEdit {
        MangaInfoEdit(
            title: title,
            author: author,
            artist: artist,
            description: description,
            genres: tags,
            status: status
        )
    }

    private var differsFromSource: Bool {
        !edit.changes(from: source).isEmpty
    }

    private var sourceLabel: String {
        source.source == LocalSource.sourceID ? "the local files" : "the source"
    }

    private func resetFields() {
        withAnimation(.snappy) {
            title = source.title
            author = source.author ?? ""
            artist = source.artist ?? ""
            description = source.description ?? ""
            status = MangaStatus(rawValue: source.status) ?? .unknown
            tags = source.sManga.genres
            newTag = ""
        }
    }
}
