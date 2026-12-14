import NovelCore
import PDFKit
import SwiftUI

/// The outline of the PDF (when it has one) and a grid of page thumbnails; a tap goes to the page.
struct NovelPDFContentsSheet: View {
    let model: NovelPDFReaderModel
    @State var initial: PDFReaderSheet
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Show", selection: $initial) {
                    Text("Contents").tag(PDFReaderSheet.contents)
                    Text("Pages").tag(PDFReaderSheet.pages)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                if initial == .contents {
                    outlineList
                } else {
                    thumbnailGrid
                }
            }
            .navigationTitle(model.novel?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(Color.novelsAccent)
        .presentationDetents([.medium, .large])
    }

    private var entries: [PdfReading.OutlineEntry] {
        PdfReading.filter(model.outline, query: query)
    }

    @ViewBuilder
    private var outlineList: some View {
        if model.outline.isEmpty {
            ContentUnavailableView(
                "No contents",
                systemImage: "list.bullet",
                description: Text("This PDF has no outline. Use Pages to browse it.")
            )
        } else {
            let current = PdfReading.currentEntry(in: model.outline, page: model.page)?.id
            ScrollViewReader { proxy in
                List(entries) { entry in
                    Button {
                        model.seek(to: entry.page)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            Capsule()
                                .fill(entry.id == current ? Color.novelsAccent : .clear)
                                .frame(width: 3, height: 26)
                                .accessibilityHidden(true)
                            Text(entry.title)
                                .font(entry.depth == 0 ? .body.weight(.semibold) : .body)
                                .lineLimit(2)
                            Spacer(minLength: 8)
                            Text("\(entry.page + 1)")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Color.novelsMuted)
                        }
                        .padding(.leading, CGFloat(entry.depth) * 16)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .id(entry.id)
                    .accessibilityAddTraits(entry.id == current ? [.isSelected] : [])
                }
                .listStyle(.plain)
                .searchable(text: $query, prompt: "Search contents")
                .onAppear {
                    if let current {
                        proxy.scrollTo(current, anchor: .center)
                    }
                }
            }
        }
    }

    private var thumbnailGrid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 14) {
                    ForEach(0 ..< model.pages, id: \.self) { index in
                        Button {
                            model.seek(to: index)
                            dismiss()
                        } label: {
                            VStack(spacing: 4) {
                                PDFThumbnail(model: model, index: index)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 4)
                                            .strokeBorder(
                                                index == model.page ? Color.novelsAccent : Color.primary.opacity(0.15),
                                                lineWidth: index == model.page ? 3 : 1
                                            )
                                    }
                                Text("\(index + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Color.novelsMuted)
                            }
                            .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .id(index)
                        .accessibilityLabel("Page \(index + 1)")
                        .accessibilityAddTraits(index == model.page ? [.isSelected] : [])
                    }
                }
                .padding(16)
            }
            .onAppear { proxy.scrollTo(model.page, anchor: .center) }
        }
    }
}

/// A page's thumbnail, drawn once when it scrolls into view and kept in the model's cache.
private struct PDFThumbnail: View {
    let model: NovelPDFReaderModel
    let index: Int
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Rectangle().fill(Color.primary.opacity(0.06)).aspectRatio(0.72, contentMode: .fit)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .onAppear {
            if let cached = model.thumbnails.object(forKey: NSNumber(value: index)) {
                image = cached
            } else if let page = model.document?.page(at: index) {
                let made = page.thumbnail(of: CGSize(width: 192, height: 256), for: .cropBox)
                model.thumbnails.setObject(made, forKey: NSNumber(value: index))
                image = made
            }
        }
        .accessibilityHidden(true)
    }
}

/// How the PDF looks: theme and brightness, layout, spread, margins, and the zoom of this book.
struct NovelPDFSettingsSheet: View {
    let model: NovelPDFReaderModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section("Theme") {
                    HStack(spacing: 12) {
                        ForEach(PdfReading.Theme.allCases, id: \.self) { theme in
                            swatch(theme)
                        }
                    }
                    .padding(.vertical, 4)
                    HStack {
                        Image(systemName: "sun.min").accessibilityHidden(true)
                        Slider(
                            value: $model.viewPrefs.brightness,
                            in: PdfReading.minBrightness ... PdfReading.maxBrightness
                        )
                        .accessibilityLabel("Brightness")
                        Image(systemName: "sun.max").accessibilityHidden(true)
                    }
                    .foregroundStyle(Color.novelsMuted)
                }
                Section("Pages") {
                    Picker("Layout", selection: $model.viewPrefs.layout) {
                        Text("Paged").tag(PdfReading.Layout.paged)
                        Text("Scroll").tag(PdfReading.Layout.scroll)
                    }
                    .pickerStyle(.segmented)
                    Picker("Two pages", selection: $model.viewPrefs.spread) {
                        Text("Auto").tag(PdfReading.Spread.auto)
                        Text("Off").tag(PdfReading.Spread.off)
                        Text("On").tag(PdfReading.Spread.on)
                    }
                    .pickerStyle(.segmented)
                    Toggle("First page alone", isOn: $model.viewPrefs.coverAlone)
                    Toggle("Crop margins", isOn: $model.viewPrefs.crop)
                }
                Section {
                    Picker("Fit", selection: Binding(
                        get: { model.bookPrefs.fit },
                        set: { model.setFit($0) }
                    )) {
                        Text("Page").tag(PdfReading.Fit.page)
                        Text("Width").tag(PdfReading.Fit.width)
                        Text("Zoom").tag(PdfReading.Fit.custom)
                    }
                    .pickerStyle(.segmented)
                    if model.bookPrefs.fit == .custom {
                        Stepper(
                            "Zoom \(Int((model.bookPrefs.zoom * 100).rounded()))%",
                            onIncrement: { model.setFit(
                                .custom,
                                zoom: PdfReading.zoomStep(from: model.bookPrefs.zoom, direction: 1)
                            ) },
                            onDecrement: { model.setFit(
                                .custom,
                                zoom: PdfReading.zoomStep(from: model.bookPrefs.zoom, direction: -1)
                            ) }
                        )
                    }
                } header: {
                    Text("This book")
                } footer: {
                    Text("Fit and zoom are remembered for this book.")
                }
            }
            .navigationTitle("Display")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(Color.novelsAccent)
        .presentationDetents([.medium, .large])
    }

    private func swatch(_ theme: PdfReading.Theme) -> some View {
        let selected = model.viewPrefs.theme == theme
        return Button {
            model.viewPrefs.theme = theme
        } label: {
            VStack(spacing: 6) {
                Text("Aa")
                    .font(.system(.title3, design: .serif, weight: .semibold))
                    .foregroundStyle(Color(hexString: theme.desk.fg))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(
                        Color(hexString: theme.desk.bg),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                selected ? Color.novelsAccent : Color.primary.opacity(0.2),
                                lineWidth: selected ? 3 : 1
                            )
                    )
                Text(theme.rawValue.capitalized).font(.caption).foregroundStyle(.primary)
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.rawValue.capitalized)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
