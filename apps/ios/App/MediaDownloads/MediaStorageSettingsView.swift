import MangaData
import SwiftUI

/// Settings → Watching → Downloads and storage: the download options, the space downloads take (the three biggest
/// titles), Remove all downloads, the cache limits and Clear media cache. Names match Android's.
struct MediaStorageSettingsView: View {
    @Bindable var settings: MediaDownloadSettings = .shared
    @State private var cacheBytes: Int64?
    @State private var confirmRemoveAll = false
    @State private var clearing = false

    private var center: MediaDownloadCenter {
        .shared
    }

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    MediaDownloadsView()
                } label: {
                    LabeledContent("Downloads", value: "\(formattedSize(center.totalBytes)) in use")
                }
                Toggle("Download only on Wi-Fi", isOn: $settings.wifiOnly)
                Picker("Downloads at once", selection: $settings.concurrent) {
                    ForEach(MediaDownloadSettings.concurrentChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                Picker("Download quality", selection: $settings.quality) {
                    ForEach(MediaDownloadSettings.qualityChoices, id: \.self) { height in
                        Text(height.map { "\($0)p" } ?? "Best available").tag(height)
                    }
                }
                Toggle("Save subtitles with downloads", isOn: $settings.saveSubtitles)
                Toggle("Delete after watching", isOn: $settings.deleteAfterWatching)
            } header: {
                Text("Downloads")
            } footer: {
                Text("Downloads keep going in the background. A downloaded episode plays first, also offline; "
                    + "Delete after watching removes it once watched, when the player moves on or closes.")
            }
            .themedRows()
            Section {
                LabeledContent("Downloads use", value: formattedSize(center.totalBytes))
                ForEach(center.bytesByTitle.prefix(3), id: \.mediaID) { title in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(ShowKind(kind: MediaKind(rawValue: title.kind) ?? .anime).accent)
                            .frame(width: 8, height: 8)
                        Text(title.title).lineLimit(1)
                        Spacer()
                        Text(formattedSize(title.bytes)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.subheadline)
                }
                Button("Remove all downloads", role: .destructive) { confirmRemoveAll = true }
                    .disabled(center.items.isEmpty)
            } header: {
                Text("Storage")
            }
            .themedRows()
            Section {
                limitPicker("Image cache", $settings.imageCacheMB, MediaDownloadSettings.imageCacheChoices)
                limitPicker("Show info cache", $settings.infoCacheMB, MediaDownloadSettings.infoCacheChoices)
                limitPicker("Stremio cache", $settings.stremioCacheMB, MediaDownloadSettings.stremioCacheChoices)
                Button {
                    clearing = true
                    Task {
                        await MediaCaches.clearAll()
                        Haptics.play(.success)
                        clearing = false
                        await measure()
                    }
                } label: {
                    HStack {
                        Text("Clear media cache")
                        Spacer()
                        if clearing {
                            ProgressView().controlSize(.small)
                        } else if let cacheBytes {
                            Text(formattedSize(cacheBytes)).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                .disabled(clearing)
            } header: {
                Text("Caches")
            } footer: {
                Text("Images are covers, banners and stills (the new limit applies after a restart). Show info is "
                    + "AniList and ani.zip answers; Stremio is catalogs, meta and streams. They are trimmed to their "
                    + "limits at every start, oldest first. Clearing keeps your downloads.")
            }
            .themedRows()
        }
        .navigationTitle("Downloads and storage")
        .themedBackground()
        .task { await measure() }
        .onChange(of: settings.wifiOnly) { center.settingsChanged() }
        .onChange(of: settings.concurrent) { center.settingsChanged() }
        .confirmationDialog(
            "Remove all video downloads?",
            isPresented: $confirmRemoveAll,
            titleVisibility: .visible
        ) {
            Button("Remove \(formattedSize(center.totalBytes))", role: .destructive) { center.removeAll() }
        }
    }

    private func measure() async {
        cacheBytes = await Task.detached { MediaCaches.totalSize() }.value
    }

    private func limitPicker(_ title: String, _ value: Binding<Int>, _ choices: [Int]) -> some View {
        Picker(title, selection: value) {
            ForEach(choices, id: \.self) { Text($0 >= 1000 ? "\($0 / 1000) GB" : "\($0) MB").tag($0) }
        }
    }
}
