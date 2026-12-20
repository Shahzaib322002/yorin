import Testing
@testable import Tachiyomi

/// Yorin, Yorin Friends and Yorin Dev can be on one phone: each runs its own CloudStream engine on its own port.
struct CloudStreamPortTests {
    @Test func eachAppHasItsOwnPort() {
        let plain = LocalExtensionsHub.port(forBundle: "app.yorin.ios")
        let friends = LocalExtensionsHub.port(forBundle: "app.yorin.ios.friends")
        let dev = LocalExtensionsHub.port(forBundle: "app.yorin.ios.dev")
        #expect(plain == 46104)
        #expect(Set([plain, friends, dev]).count == 3)
    }
}
