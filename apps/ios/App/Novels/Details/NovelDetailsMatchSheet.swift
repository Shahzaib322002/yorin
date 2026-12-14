import MangaData
import NovelCore
import SwiftUI

/// "Change match" / "Find details": search the catalogs of this kind of entry, pick one by hand. A manual link is never
/// overridden by auto-match.
struct NovelDetailsMatchSheet: View {
    let novel: NovelRecord
    let model: NovelCatalogDetailsModel

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @State private var results: [NovelCatalogDetails] = []
    @State private var failed: [String] = []
    @State private var searching = true
    @State private var errorText: String?
    @State private var choosing: String?
    @State private var retry = 0

    init(novel: NovelRecord, model: NovelCatalogDetailsModel) {
        self.novel = novel
        self.model = model
        _query = State(initialValue: novel.title)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Title or author", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .frame(minHeight: 44)
                }
                .listRowBackground(Color.clear)
                Section {
                    if searching, results.isEmpty {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if let errorText {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(errorText, systemImage: "wifi.slash")
                                .font(.footnote)
                                .foregroundStyle(Color.novelsMuted)
                            Button("Retry") { retry += 1 }
                                .buttonStyle(.bordered)
                                .frame(minHeight: 44)
                        }
                    } else if results.isEmpty {
                        Text("No results").foregroundStyle(Color.novelsMuted)
                    }
                    ForEach(results, id: \.self) { result in
                        row(result)
                    }
                } footer: {
                    if !failed.isEmpty {
                        Text("\(failed.joined(separator: " and ")) did not answer. Showing the rest.")
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .themedBackground()
            .navigationTitle(model.isLinked ? "Change match" : "Find details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task(id: "\(query)|\(retry)") { await search() }
        }
        .presentationDetents([.large])
    }

    private func search() async {
        searching = true
        // Typing searches after a short pause.
        if !(retry > 0) {
            try? await Task.sleep(for: .milliseconds(450))
        }
        guard !Task.isCancelled else { return }
        do {
            let answer = try await NovelDetailsService(app: app).search(novel, text: query)
            guard !Task.isCancelled else { return }
            results = answer.results
            failed = answer.failed
            errorText = nil
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            errorText = error.localizedDescription
        }
        searching = false
    }

    private func row(_ result: NovelCatalogDetails) -> some View {
        let current = model.details.map { $0.catalog == result.catalog && $0.id == result.id } ?? false
        let key = "\(result.catalog.rawValue):\(result.id)"
        return HStack(alignment: .top, spacing: 12) {
            NovelCoverView(title: result.title, coverURL: result.coverUrl, cornerRadius: 4)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title).font(.subheadline.weight(.semibold)).lineLimit(3)
                let by = [result.authors.first, result.year.map(String.init)].compactMap(\.self)
                    .joined(separator: " \u{B7} ")
                if !by.isEmpty {
                    Text(by).font(.footnote).foregroundStyle(Color.novelsMuted)
                }
                Text(result.catalog.label).font(.caption).foregroundStyle(Color.novelsMuted)
            }
            Spacer(minLength: 8)
            if current {
                Text("Current").font(.footnote.weight(.semibold)).foregroundStyle(Color.novelsMuted)
            } else if choosing == key {
                ProgressView()
            } else {
                Button("Use this") { choose(result, key: key) }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func choose(_ result: NovelCatalogDetails, key: String) {
        choosing = key
        Task {
            do {
                try await model.choose(novel, result, app: app)
                dismiss()
            } catch {
                errorText = error.localizedDescription
                choosing = nil
            }
        }
    }
}
