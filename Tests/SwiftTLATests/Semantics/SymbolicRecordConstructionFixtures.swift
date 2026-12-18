import SwiftTLA
import SwiftTLAMacros

/// Nested records built from a configured record and from the previous state: `packet` starts from `start` and each
/// step rebuilds it with the next value.
@TLAModel
struct SymbolicRecordConstructionModel {
    struct Payload: Hashable, Sendable {
        let value: Int
    }
    struct Packet: Hashable, Sendable { let payload: Payload; let ready: Bool }

    @TLADomain(SetExpr<Payload>.literal(
            Payload(value: 0), Payload(value: 1), Payload(value: 2), Payload(value: 3)
        )) package let start: Payload

    private(set) var packet: Packet

    init(start: Payload) {
        self.start = start
        packet = Packet(payload: Payload(value: start.value), ready: false)
    }

    @Action("advance") mutating func advance() throws {
        try require(packet.payload.value < 4)
        let saved = packet
        packet = Packet(payload: Payload(value: saved.payload.value + 1), ready: true)
    }

    // The run stops at value 4, so the scenario selects no deadlock check.
    static func scenarios() throws -> [Machine.ValidationScenario] {
        [.run("configured", label: "Configured", configuration: try .init(start: Payload(value: 2)), checking: [], deadlock: nil)]
    }
}
