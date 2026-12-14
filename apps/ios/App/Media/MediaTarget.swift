import MangaData

/// A title to open: where it lives, plus what the list already knows so the detail page draws at once.
struct MediaTarget: Hashable, Sendable {
    var sourceID: Int64
    var url: String
    var title: String
    var coverURL: String?
    var kind: MediaKind = .anime
}
