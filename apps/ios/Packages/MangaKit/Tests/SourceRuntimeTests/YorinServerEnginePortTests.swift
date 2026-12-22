import Testing
@testable import SourceRuntime

struct YorinServerEnginePortTests {
    @Test func loopbackEngineAddresses() {
        for port in 46104 ... 46106 {
            #expect(YorinServerEnginePort.isEngineLoopback("http://127.0.0.1:\(port)"))
        }
        #expect(YorinServerEnginePort.isEngineLoopback("http://localhost:46105/x"))
        #expect(!YorinServerEnginePort.isEngineLoopback("http://192.168.1.5:4610"))
        #expect(!YorinServerEnginePort.isEngineLoopback("http://192.168.1.5:46104"))
        #expect(!YorinServerEnginePort.isEngineLoopback("http://127.0.0.1:4610"))
        #expect(!YorinServerEnginePort.isEngineLoopback("http://127.0.0.1:46107"))
    }

    @Test func retargetMovesAndIsIdempotent() {
        let current = "http://127.0.0.1:46106"
        let moved = YorinServerEnginePort.retarget("http://127.0.0.1:46104", to: current)
        #expect(moved == current)
        #expect(YorinServerEnginePort.retarget(current, to: current) == nil)
        #expect(YorinServerEnginePort.retarget("http://192.168.1.5:4610", to: current) == nil)
        #expect(YorinServerEnginePort.retarget("http://127.0.0.1:46104/tok/x/manifest.json", to: current)
            == "http://127.0.0.1:46106/tok/x/manifest.json")
    }

    @Test func addonsMoveWithTheServerId() {
        let old = YorinServerRules.serverID("http://127.0.0.1:46104")
        let new = YorinServerRules.serverID("http://127.0.0.1:46106")
        let map = ["\(YorinServerRules.addonKeyScheme)\(old)/Foo": "row1", "other": "row2"]
        let out = YorinServerEnginePort.rekeyAddons(map, from: old, to: new)
        #expect(out == ["\(YorinServerRules.addonKeyScheme)\(new)/Foo": "row1", "other": "row2"])
        #expect(YorinServerEnginePort.rekeyAddons(out, from: old, to: new) == out)
    }
}
