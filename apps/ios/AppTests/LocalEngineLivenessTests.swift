import XCTest
@testable import Tachiyomi

final class LocalEngineLivenessTests: XCTestCase {
    func testAnsweringIsAlive() {
        XCTAssertEqual(LocalEngineLiveness.verdict(answered: true, busy: false, previousMisses: 2), .alive)
    }

    func testBusyEngineIsNeverStopped() {
        XCTAssertEqual(LocalEngineLiveness.verdict(answered: false, busy: true, previousMisses: 10), .working)
    }

    func testStoppedOnlyAfterSeveralMisses() {
        XCTAssertEqual(
            LocalEngineLiveness.verdict(answered: false, busy: false, previousMisses: 0),
            .suspect(misses: 1)
        )
        XCTAssertEqual(
            LocalEngineLiveness.verdict(answered: false, busy: false, previousMisses: 1),
            .suspect(misses: 2)
        )
        XCTAssertEqual(LocalEngineLiveness.verdict(answered: false, busy: false, previousMisses: 2), .stopped)
    }

    func testOutOfMemoryIsPutInPlainWords() {
        XCTAssertTrue(LocalEngineLiveness.friendly("java.lang.OutOfMemoryError: Java heap space").contains("too big"))
        XCTAssertEqual(LocalEngineLiveness.friendly("Bad extension"), "Bad extension")
    }

    func testHeapFollowsDeviceCappedByWhatIsLeft() {
        let gb: UInt64 = 1_073_741_824
        XCTAssertEqual(LocalEngineLiveness.heapMegabytes(physicalMemory: 5_600_000_000, availableMemory: nil), 768)
        XCTAssertEqual(
            LocalEngineLiveness.heapMegabytes(physicalMemory: 5_600_000_000, availableMemory: UInt64(2.8 * Double(gb))),
            768
        )
        XCTAssertEqual(
            LocalEngineLiveness.heapMegabytes(physicalMemory: 3_800_000_000, availableMemory: UInt64(1.7 * Double(gb))),
            512
        )
        XCTAssertEqual(LocalEngineLiveness.heapMegabytes(physicalMemory: 7_600_000_000, availableMemory: 6 * gb), 1024)
        // The app already holds a lot: the heap shrinks, never below 256.
        XCTAssertEqual(LocalEngineLiveness.heapMegabytes(physicalMemory: 5_600_000_000, availableMemory: gb), 384)
        XCTAssertEqual(
            LocalEngineLiveness.heapMegabytes(physicalMemory: 5_600_000_000, availableMemory: 300_000_000),
            256
        )
        XCTAssertEqual(LocalEngineLiveness.heapMegabytes(physicalMemory: 2_000_000_000, availableMemory: 0), 256)
    }

    func testStatusParsingAndDecision() throws {
        let json = #"{"running":true,"listening":false,"busy":false,"phase":null,"extension":null,"version":"1.2.0","runtime":7}"#
        let status = try XCTUnwrap(LocalEngineLiveness.Status.parse(Data(json.utf8)))
        XCTAssertEqual(status.runtime, 7)
        XCTAssertEqual(LocalEngineLiveness.action(for: status), .rebind)
        var busy = status
        busy.busy = true
        busy.phase = "converting"
        XCTAssertEqual(LocalEngineLiveness.action(for: busy), .working)
        XCTAssertEqual(busy.phaseText, "Preparing for this iPhone…")
        busy.busy = false
        busy.listening = true
        XCTAssertEqual(LocalEngineLiveness.action(for: busy), .none)
        XCTAssertNil(LocalEngineLiveness.Status.parse(Data(#"{"error":{"code":"unknownMethod"}}"#.utf8)))
    }

    func testVersionLineAndNewErrors() {
        XCTAssertEqual(LocalEngineLiveness.versionLine(version: "1.2.0", runtime: 7), "Engine 1.2.0 · runtime 7")
        XCTAssertEqual(LocalEngineLiveness.versionLine(version: nil, runtime: 7), "runtime 7")
        XCTAssertTrue(LocalEngineLiveness.friendly("This extension is too large for this device's memory.")
            .contains("too big"))
        XCTAssertTrue(LocalEngineLiveness.friendly("This extension is too complex to run on this device.")
            .contains("too complex"))
    }

    func testRetryBudgetIsShort() {
        XCTAssertEqual(LocalEngineLiveness.retryDelays.count, LocalEngineLiveness.missesBeforeStopped - 1)
    }
}
