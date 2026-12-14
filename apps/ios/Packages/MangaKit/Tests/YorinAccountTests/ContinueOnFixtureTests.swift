import Foundation
import Testing
@testable import YorinAccount

/// The `continueOn` group of `contracts/fixtures/logic-cases.json`, the "Continue on" choice rules every Yorin app
/// must pass.
enum ContinueOnFixtures {
    struct Progress: Decodable {
        var itemKey: String
        var unitKey: String
        var position: Int64
        var updatedAt: Int64
    }

    struct Card: Decodable, Equatable {
        var deviceId: String
        var state: String
        var unitKey: String
        var position: Int64
    }

    struct Pick: Decodable, Sendable, CustomTestStringConvertible {
        var name: String
        var thisDevice: String
        var now: Int64
        var records: [NowPlayingRecord]
        var localProgress: [Progress]
        var dismissed: [ContinueOnDismissal]
        var expect: [Card]

        var testDescription: String {
            name
        }
    }

    struct Estimate: Decodable, Sendable, CustomTestStringConvertible {
        var name: String
        var now: Int64
        var record: NowPlayingRecord
        var expect: Int64

        var testDescription: String {
            name
        }
    }

    struct Group: Decodable {
        var pick: [Pick]
        var estimate: [Estimate]
    }

    struct File: Decodable {
        var continueOn: Group
    }

    static func group() throws -> Group {
        var url = URL(fileURLWithPath: #filePath)
        // ContinueOnFixtureTests.swift, YorinAccountTests, Tests, MangaKit, Packages, ios, apps.
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        let data = try Data(contentsOf: url.appendingPathComponent("contracts/fixtures/logic-cases.json"))
        return try JSONDecoder().decode(File.self, from: data).continueOn
    }
}

struct ContinueOnFixtureTests {
    @Test func fixtureHasCases() throws {
        let group = try ContinueOnFixtures.group()
        #expect(group.pick.count >= 20)
        #expect(group.estimate.count >= 6)
    }

    @Test(arguments: try ContinueOnFixtures.group().pick)
    func pickCase(_ fixture: ContinueOnFixtures.Pick) {
        let cards = ContinueOn.pick(
            fixture.records,
            thisDeviceId: fixture.thisDevice,
            nowMs: fixture.now,
            localProgress: fixture.localProgress.map {
                ContinueOnLocalProgress(itemKey: $0.itemKey, unitKey: $0.unitKey, position: $0.position, updatedAt: $0.updatedAt)
            },
            dismissed: Set(fixture.dismissed)
        )
        let got = cards.map {
            ContinueOnFixtures.Card(
                deviceId: $0.deviceId,
                state: $0.record.state.rawValue,
                unitKey: $0.record.unitKey,
                position: $0.position(at: fixture.now)
            )
        }
        #expect(got == fixture.expect)
    }

    @Test(arguments: try ContinueOnFixtures.group().estimate)
    func estimateCase(_ fixture: ContinueOnFixtures.Estimate) {
        #expect(ContinueOn.estimatedPosition(fixture.record, nowMs: fixture.now) == fixture.expect)
    }
}
