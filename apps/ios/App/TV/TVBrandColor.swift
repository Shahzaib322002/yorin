import SwiftUI

/// `Theme/Brand.swift` is shared with the iOS app, which has its own `Color(hex:)` (in `AppTheme`). The TV target has
/// no `AppTheme`, so this forwards to the TV initialiser. It lives in App/TV, which the iOS targets exclude, so the
/// two can never collide.
extension Color {
    init(hex: UInt32) {
        self.init(tvHex: hex)
    }
}
