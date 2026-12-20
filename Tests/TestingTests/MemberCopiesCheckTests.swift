import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

/// A lamp that says when it switches.
@TLAModel(outputs: CopiesLampOut.self)
struct CopiesLamp {
    private(set) var on = false

    @Action mutating func toggle() {
        on = !on
        outputs.switched(on: on)
    }
}

@Outputs enum CopiesLampOut: Hashable, Sendable { case switched(on: Bool) }

/// Pairs lamps and counts the lit ones from what they say. Unpairing a lit lamp forgets to count it down.
@TLAModel
struct CopiesRoom {
    @Owned private(set) var lamps: [MemberID<CopiesLamp>: CopiesLamp] = [:]
    private(set) var lit = 0

    @Action mutating func pair(_ id: MemberID<CopiesLamp>) throws {
        try #when(lamps[id] == nil)
        lamps[id] = CopiesLamp()
    }

    @Action mutating func toggle(_ id: MemberID<CopiesLamp>) throws {
        try #when(lamps[id] != nil)
        lamps[id]?.toggle()
    }

    @Action mutating func unpair(_ id: MemberID<CopiesLamp>) throws {
        try #when(lamps[id] != nil)
        lamps[id] = nil
    }

    @Outputs(of: \Self.lamps)
    private mutating func lampSaid(_ output: CopiesLampOut, from id: MemberID<CopiesLamp>) {
        switch output {
        case .switched(let on): lit += on ? 1 : -1
        }
    }

    @Invariant var litCounted: Bool { lit == lamps.values.filter { $0.on }.count }
}

struct MemberCopiesCheckTests {
    @Test("The report says the check is bounded, and the trace names the copy")
    func bounded() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(CopiesRoom.self, copies: [\.lamps: 2])
        } matching: { $0.comments.contains { $0.rawValue.contains("violated litCounted") } }
        let report = try #require(finding)
        #expect(report.copies == ["lamps": 2])
        #expect(report.bounds == ["2 lamps at once"])
        #expect(report.description.contains("Bounded: 2 lamps at once"), "\(report)")
        let steps = try #require(report.trace).steps
        #expect(steps.count == 4, "\(report)")
        #expect(steps.last?.state["self.lit"] == "1", "\(report)")
        #expect(steps.map { $0.state["lamps[CopiesLamp1].on"] } == [nil, "false", "true", nil], "\(report)")
        #expect(report.description.contains("handle self.lampSaid"), "\(report)")
        let value = try report.replay(on: CopiesRoom.Machine.self)
        #expect(try value._systemModel().lit == 1)
        #expect(try value._systemModel().lamps.isEmpty)
    }
}
