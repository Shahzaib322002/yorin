import Foundation
import MangaData

/// What one sync did with setup rows.
public struct SetupSyncReport: Sendable, Equatable {
    /// Rows pulled and merged this sync.
    public var pulled = 0
    public var pushed = 0
    /// Items set up on this device (installed, added or updated).
    public var installed = 0
    public var removed = 0
    public var needsUser = 0
    public var failed = 0
    /// This device's own changes found since the last sync.
    public var collected = 0
    /// Why part of setup sync didn't finish (pushing or catching up); the library sync went on.
    public var error: String?

    public init() {}

    /// Something the user should hear about: items were set up or removed here.
    public var changedDevice: Bool {
        installed > 0 || removed > 0
    }
}

/// This device's side of setup sync: what it has, and how it sets up what the account holds (the app's managers).
public protocol SetupSyncDevice: Sendable {
    /// The device's setup as it is now.
    func collect() async -> SetupCollection
    /// Plans and applies the mirror's pending rows. Called after each pull.
    func apply(mirror: SetupMirror) async -> SetupSyncReport
}

/// The setup half of a sync (`CloudSyncEngine` runs it around the library rows).
public struct SetupSyncHooks: Sendable {
    public let mirror: SetupMirror
    public let device: any SetupSyncDevice

    public init(mirror: SetupMirror, device: any SetupSyncDevice) {
        self.mirror = mirror
        self.device = device
    }
}
