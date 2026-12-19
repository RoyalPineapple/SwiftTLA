import PortTestScope
import PortRegistry
import UpstreamPorts
import SwiftTLA
import Testing
import UpstreamParity

@Suite(PublishedPortsScope())
struct LockHSCorpusStutteringTests {
    @Test("both published refinements observe the complete target state, including the program counters")
    func publishedRefinements() throws {
        let scenario = try #require(LockHSChecks.scenarios.map(\.request).first)
        let graph = try scenario.explore(maximumStates: 100)
        #expect(graph.refinementFailures.isEmpty)
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.refinementNames == ["Spec", "PSpec"])
        #expect(rendered.checkNames == ["LockInv", "TypeOKHS", "InvHS", "Spec", "PSpec"])
        #expect(Set(rendered.tlaBundle.imports.map(\.name)).isSuperset(of: ["Lock", "Peterson"]))
        let initial = try LockModel.Machine.makeMachine()
        let advanced = try LockModel.Machine._machineForRefinement(.init(lock: 1, pc: [1: "l1", 2: "l0"]), configuration: .init())
        #expect(advanced.state == initial.state)
        #expect(advanced.snapshot != initial.snapshot)
        #expect(try initial.successors().contains { $0.machine.snapshot == advanced.snapshot })
        #expect(throws: TLAStateProjectionDiagnostic.self) {
            try LockModel.Machine._machineForRefinement(.init(lock: 1, pc: [1: "a0", 2: "l0"]), configuration: .init())
        }
    }

    @Test("only the acquiring process can advance the two stutters, and only the first changes turn")
    func acquisitionHistory() throws {
        let initial = try LockHSModel.Machine.makeMachine()
        var machine = try #require(initial.successors(for: .advanceOutsideAcquisition).first { $0.state.locations[1] == "l1" })
        try machine.send(.acquireLockOrAdvanceHistory(process: 1))
        let acquired = machine.state
        #expect(acquired.lock == 0 && acquired.locations[1] == "cs")
        guard case .second(let pending) = acquired.acquisition else {
            Issue.record("Expected a pending acquisition after taking the lock")
            return
        }
        #expect(pending.id == .acquire && pending.ctxt == 1 && pending.val == 2)
        #expect(acquired.turnHistory == 1)
        #expect(try !machine.isEnabled(.advanceOutsideAcquisition))
        #expect(try !machine.isEnabled(.acquireLockOrAdvanceHistory(process: 2)))
        try machine.send(.acquireLockOrAdvanceHistory(process: 1))
        #expect(machine.state.turnHistory == 2)
        guard case .second(let advanced) = machine.state.acquisition else {
            Issue.record("Expected one pending stutter")
            return
        }
        #expect(advanced.id == pending.id && advanced.ctxt == pending.ctxt && advanced.val == 1)
        #expect(machine.state.locations == acquired.locations && machine.state.lock == acquired.lock)
        try machine.send(.acquireLockOrAdvanceHistory(process: 1))
        guard case .first(let idle) = machine.state.acquisition else {
            Issue.record("Expected idle acquisition history after the last stutter")
            return
        }
        #expect(idle.top == .idle)
        #expect(machine.state.locations == acquired.locations && machine.state.lock == acquired.lock && machine.state.turnHistory == 2)
        #expect(try machine.isEnabled(.advanceOutsideAcquisition))
    }
}
