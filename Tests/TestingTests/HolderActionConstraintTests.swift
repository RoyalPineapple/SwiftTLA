@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

struct HolderActionConstraintTests {
    @Test("The declared method sees the same owned latch before and after the complete holder action")
    func ownerTransition() throws {
        typealias Machine = _CheckedSubject<HolderAdmission>
        let start = try Machine(configuredWith: .init())
        #expect(!HolderLatch.hasActionConstraint)
        #expect(Machine.hasActionConstraint)
        #expect(Machine.actionConstraintNames == ["RaiseLatch"])
        let methods = HolderAdmission._SwiftTLASystem._actionConstraints
        #expect(methods.map(\.name) == ["RaiseLatch"])
        #expect(methods.map(\.observesSystem) == [.fields])

        var touched = start
        try touched.step(.touch)
        #expect(try touched._liveState.touched)
        #expect(try !touched._liveState.latch.raised)
        #expect(try !start.satisfiesActionConstraint(to: touched))

        var raised = start
        try raised.step(.flip)
        #expect(try raised._liveState.latch.raised)
        #expect(try start.satisfiesActionConstraint(to: raised))
        var lowered = raised
        try lowered.step(.flip)
        #expect(lowered.snapshot == start.snapshot)
        #expect(try !raised.satisfiesActionConstraint(to: lowered))

        let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 2,
            checking: .init(properties: [], checkDeadlock: false))
        let rows = graph.transitions
        #expect(Set(rows.keys) == [start.snapshot, raised.snapshot])
        #expect(rows[start.snapshot]?.map(\.action) == [.flip])
        #expect(rows[raised.snapshot]?.isEmpty == true)
    }
}
