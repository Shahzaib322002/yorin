import Foundation
import Testing
@testable import Tachiyomi

/// A pasted CloudStream repository gets its card at once: the offer doesn't wait for this iPhone's engine, and
/// the engine is started once however many ask.
@MainActor
struct CloudStreamQuickOfferTests {
    private func hub() -> YorinServerHub {
        let defaults = UserDefaults(suiteName: "CloudStreamQuickOfferTests.\(UUID().uuidString)")!
        return YorinServerHub(defaults: defaults)
    }

    @Test func offersThisIPhoneBeforeTheEngineStarts() {
        let hub = hub()
        hub.startOnThisIPhone = { nil }
        let offer = hub.quickCloudStreamOffer(url: "https://example.org/repo.json")
        #expect(offer?.serverID == YorinServerHub.thisIPhonePending)
        #expect(offer?.kind == .cloudstream)
        #expect(offer?.url == "https://example.org/repo.json")
    }

    @Test func noOfferWithoutAnyEngine() {
        #expect(hub().quickCloudStreamOffer(url: "https://example.org/repo.json") == nil)
    }

    @Test func concurrentStartsShareOneStart() async {
        let hub = hub()
        var starts = 0
        hub.startOnThisIPhone = {
            starts += 1
            try? await Task.sleep(for: .milliseconds(50))
            return nil
        }
        async let first = hub.connectOnThisIPhone()
        async let second = hub.connectOnThisIPhone()
        _ = await (first, second)
        #expect(starts == 1)
    }

    @Test func addingWithoutAnEngineFails() async {
        let hub = hub()
        hub.startOnThisIPhone = { nil }
        let offer = YorinServerHub.RepoOffer(
            serverID: YorinServerHub.thisIPhonePending, serverName: "this iPhone",
            kind: .cloudstream, url: "https://example.org/repo.json"
        )
        await #expect(throws: (any Error).self) { try await hub.add(offer) }
    }
}
