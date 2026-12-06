import UpstreamPorts
import Testing
@testable import SwiftTLA
import UpstreamParity

struct BoulangerCorpusExecutionTests {
    @Test("configured Boulanger dispatch retains all process and ambiguous successors")
    func nativeProcessControl() throws {
        let scenario = try #require(try BoulangerModel.Machine.validationScenarios().first)
        let initial = try scenario.initialMachines()
        #expect(initial.count == 1)
        var machine = try #require(initial.first)
        #expect(machine.state.num == [1: 0, 2: 0, 3: 0])
        #expect(machine.state.flag == [1: false, 2: false, 3: false])
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(Set(BoulangerModel.Machine.Property.allCases) == [.TypeOK, .Inv, .MutualExclusion])
        #expect(try Set(machine.enabledActions()) == [
            .ncs(process: 1), .ncs(process: 2), .ncs(process: 3)
        ])

        let successors = try machine.successors().filter { $0.action == .ncs(process: 1) }
        #expect(successors.count == 1)
        try machine.send(.ncs(process: 1))
        #expect(machine.snapshot == successors.first?.machine.snapshot)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(try Set(machine.enabledActions()) == [
            .ncs(process: 2), .ncs(process: 3), .e1(process: 1)
        ])

        let choices = try machine.successors().filter { $0.action == .e1(process: 1) }
        #expect(Set(choices.map { $0.machine.snapshot }).count == 2)
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        var streamed: [BoulangerModel.Machine.Snapshot] = []
        let found = try machine.visitSuccessors(checking: &context) { action, successor in
            if action == .e1(process: 1) { streamed.append(successor.snapshot) }
            return true
        }
        #expect(found)
        #expect(streamed == choices.map { $0.machine.snapshot })
        for choice in choices {
            #expect(try choice.machine.violatedInvariants(atLevel: 1).isEmpty)
        }
        let before = machine.snapshot
        do {
            try machine.send(.e1(process: 1))
            Issue.record("Distinct control successors must remain ambiguous")
        } catch GeneratedMachineError.ambiguousAction {}
        #expect(machine.snapshot == before)
        #expect(try machine.isEnabled(.e1(process: 1)))
    }
}
