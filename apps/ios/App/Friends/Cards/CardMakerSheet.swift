import SwiftUI

/// "Make a card" from a capture: the image and the series it came from.
struct CardMakeRequest: Identifiable {
    let id = UUID()
    let image: UIImage
    let context: CardSeriesContext
}

/// Crop (a fixed 10:11 frame over the capture, pan and zoom), then summon and reveal.
struct CardMakerSheet: View {
    let request: CardMakeRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var zoom: CGFloat = 1
    @State private var zoomAtStart: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var offsetAtStart: CGSize = .zero
    @State private var started = false
    /// The optional character name; never prefilled or remembered.
    @State private var cardName = ""
    @FocusState private var nameFocused: Bool
    private var store: CardStore {
        .shared
    }

    var body: some View {
        NavigationStack {
            Group {
                if started {
                    CardPullStage(phase: store.pull, retry: { started = false; store.resetPull() }, done: { dismiss() })
                } else {
                    cropper
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(started ? "" : "Make a card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(started ? "Close" : "Cancel") { dismiss() }
                        .disabled(store.pull == .uploading || store.pull == .summoning)
                }
            }
        }
        .interactiveDismissDisabled(store.pull == .uploading || store.pull == .summoning)
        .onAppear { store.resetPull() }
    }

    private var pixelSize: CGSize {
        CGSize(
            width: request.image.size.width * request.image.scale,
            height: request.image.size.height * request.image.scale
        )
    }

    private var cropper: some View {
        VStack(spacing: 16) {
            GeometryReader { proxy in
                let frame = CardCrop.frame(in: proxy.size)
                let scale = CardCrop.baseScale(image: pixelSize, frame: frame.size) * zoom
                let shown = CardCrop.clamped(offset: offset, image: pixelSize, frame: frame.size, zoom: zoom)
                ZStack {
                    // Where the panel doesn't cover the frame (zoomed out past aspect-fill).
                    Color(cgColor: CardArtFill.grey)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                    Image(uiImage: request.image)
                        .resizable()
                        .frame(width: pixelSize.width * scale, height: pixelSize.height * scale)
                        .position(x: frame.midX + shown.width, y: frame.midY + shown.height)
                    CropShade(hole: frame)
                }
                .contentShape(Rectangle())
                .gesture(gestures(frame: frame.size))
                .onChange(of: proxy.size) { old, new in
                    // The keyboard (or a rotation) resizes the frame: keep the same crop.
                    let ratio = CardCrop.frame(in: new).width / CardCrop.frame(in: old).width
                    offset = CGSize(width: offset.width * ratio, height: offset.height * ratio)
                    offsetAtStart = offset
                }
                .overlay(alignment: .bottom) {
                    Button { pull(frame: frame.size) } label: {
                        Label("Summon card", systemImage: "sparkles")
                            .font(.headline)
                            .frame(maxWidth: 320)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.bottom, 8)
                }
            }
            CardNameField(text: $cardName, focused: $nameFocused)
                .padding(.horizontal, 24)
            if !nameFocused {
                Text("Pinch and drag to frame the panel (zoom out to fit all of it). The judge sees this crop.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Text("Pulled today \(store.pulledToday[store.me ?? ""] ?? 0)/\(CardRules.dailyLimit)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.bottom, 8)
            }
        }
        .padding(.bottom, nameFocused ? 8 : 0)
        .task {
            if let me = store.me {
                await store.loadPulledToday(me)
            }
        }
    }

    private func gestures(frame: CGSize) -> some Gesture {
        let drag = DragGesture()
            .onChanged { value in
                offset = CGSize(
                    width: offsetAtStart.width + value.translation.width,
                    height: offsetAtStart.height + value.translation.height
                )
            }
            .onEnded { _ in
                offset = CardCrop.clamped(offset: offset, image: pixelSize, frame: frame, zoom: zoom)
                offsetAtStart = offset
            }
        let pinch = MagnifyGesture()
            .onChanged { value in
                zoom = CardCrop.clampedZoom(zoomAtStart * value.magnification, image: pixelSize, frame: frame)
            }
            .onEnded { _ in
                zoomAtStart = zoom
                offset = CardCrop.clamped(offset: offset, image: pixelSize, frame: frame, zoom: zoom)
                offsetAtStart = offset
            }
        return drag.simultaneously(with: pinch)
    }

    private func pull(frame: CGSize) {
        let rect = CardCrop.frameRect(image: pixelSize, frame: frame, zoom: zoom, offset: offset)
        guard let upload = CardArtExport.upload(request.image, frame: rect) else { return }
        let name = CardRules.normalizedName(cardName)
        nameFocused = false
        started = true
        Haptics.play(.press)
        Task { await store.pull(jpeg: upload.jpeg, context: request.context, name: name, artFill: upload.fill) }
    }
}

/// "Character name (optional)": one line, at most `CardRules.nameLimit` characters, with a
/// counter once it gets close. Empty lets the AI name the card.
struct CardNameField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    /// The counter shows from this many characters on.
    static let counterFrom = CardRules.nameLimit - 8

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Character name (optional)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .accessibilityHidden(true)
                Spacer()
                if text.count >= Self.counterFrom {
                    Text("\(text.count)/\(CardRules.nameLimit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(text.count >= CardRules.nameLimit ? Color.orange : .white.opacity(0.6))
                        .accessibilityLabel("\(text.count) of \(CardRules.nameLimit) characters")
                }
            }
            TextField(
                "Character name (optional)",
                text: $text,
                prompt: Text("Leave empty and the AI names it").foregroundStyle(.white.opacity(0.4))
            )
            .focused(focused)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onSubmit { focused.wrappedValue = false }
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            .onChange(of: text) { _, new in
                let limited = CardRules.limitedNameInput(new)
                if limited != new {
                    text = limited
                }
            }
            .accessibilityLabel("Character name, optional")
            .accessibilityHint("Up to \(CardRules.nameLimit) characters. Leave empty and the AI names the card.")
        }
    }
}

/// Darkens everything outside the crop frame and outlines it.
private struct CropShade: View {
    let hole: CGRect

    var body: some View {
        ZStack {
            Path { path in
                path.addRect(CGRect(x: -2000, y: -2000, width: 6000, height: 6000))
                path.addRoundedRect(in: hole, cornerSize: CGSize(width: 14, height: 14))
            }
            .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.white.opacity(0.9), lineWidth: 2)
                .frame(width: hole.width, height: hole.height)
                .position(x: hole.midX, y: hole.midY)
        }
        .allowsHitTesting(false)
    }
}
