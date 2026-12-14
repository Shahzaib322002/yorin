import Observation

/// The part of iOS's `MediaModeStore` the shared media tracking calls when it changes the library. The TV reloads its
/// pages from the database, so there is nothing to bump here.
@MainActor
@Observable
final class MediaModeStore {
    static let shared = MediaModeStore()

    func libraryChanged() {}
}
