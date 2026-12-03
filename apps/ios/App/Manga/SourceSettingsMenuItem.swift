import MangaCore
import SwiftUI

/// "Source settings" in the series page's ⋯ menu, for sources with settings
/// (`ConfigurableSource`), as Browse's source screen offers them.
struct SourceSettingsMenuItem: View {
    let sourceID: Int64?

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate

    var body: some View {
        if let sourceID, app.catalog(id: sourceID) is ConfigurableSource {
            Button("Source settings", systemImage: "gearshape") {
                navigate(.sourceSettings(id: sourceID))
            }
        }
    }
}
