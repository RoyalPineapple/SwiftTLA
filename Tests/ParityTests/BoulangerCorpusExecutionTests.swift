import UpstreamPorts
import PortRegistry
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import UpstreamParity

struct BoulangerCorpusExecutionTests {
    private typealias Machine = BoulangerModel.Machine

    @Test("configured Boulanger dispatch retains all process and ambiguous successors")
    func nativeProcessControl() throws {
        let scenario = BoulangerChecks.mcBoulanger.request
        let initial = try scenario.initialMachines()
        #expect(initial.count == 1)
        var machine = try #require(initial.first)
        #expect(machine.state.numbers == TotalMap([1: 0, 2: 0, 3: 0]))
        #expect(machine.state.choosing == TotalMap([1: false, 2: false, 3: false]))
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(Set(BoulangerModel.Machine.Property.allCases) == [.TypeOK, .Inv, .MutualExclusion])
        #expect(try Set(machine.enabledActions()) == [
            .outside(process: 1), .outside(process: 2), .outside(process: 3)
        ])

        let outside = BoulangerModel.Action.outside(process: 1)
        #expect(try machine.formalCall(for: outside) == FormalActionCall(name: "ncs", arguments: [.int(1)]))
        let successors = try machine.successors().filter { $0.action == outside }
        #expect(successors.count == 1)
        try machine.step(outside)
        #expect(machine.snapshot == successors.first?.machine.snapshot)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(try Set(machine.enabledActions()) == [
            .outside(process: 2), .outside(process: 3), .beginChoosing(process: 1)
        ])

        let begin = BoulangerModel.Action.beginChoosing(process: 1)
        #expect(try machine.formalCall(for: begin) == FormalActionCall(name: "e1", arguments: [.int(1)]))
        let choices = try machine.successors().filter { $0.action == begin }
        #expect(Set(choices.map { $0.machine.snapshot }).count == 2)
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        var streamed: [BoulangerModel.Machine.Snapshot] = []
        let found = try machine.visitSuccessors(checking: &context) { action, successor in
            if action == begin { streamed.append(successor.snapshot) }
            return true
        }
        #expect(found)
        #expect(streamed == choices.map { $0.machine.snapshot })
        for choice in choices {
            #expect(try choice.machine.violatedInvariants(atLevel: 1).isEmpty)
        }
        let before = machine.snapshot
        do {
            try machine._step(begin)
            Issue.record("Distinct control successors must remain ambiguous")
        } catch GeneratedMachineError.ambiguousAction {}
        #expect(machine.snapshot == before)
        #expect(try machine.isEnabled(begin))
    }

    @Test("passing a peer advances to the critical section only when it was the last peer", arguments: [2, 3])
    func waitingTurnContinuation(process: Int) throws {
        var machine = try #require(try BoulangerChecks.mcBoulanger.request.initialMachines().first)
        let scan = BoulangerModel.Action.findMaximum(process: process)
        let choose = BoulangerModel.Action.chooseTicket(process: process)
        let finish = BoulangerModel.Action.finishChoosing(process: process)
        let select = BoulangerModel.Action.selectPeer(process: process)
        let wait = BoulangerModel.Action.waitForTicket(process: process)
        let critical = BoulangerModel.Action.criticalSection(process: process)

        try machine.step(.outside(process: process))
        machine = try successor(of: machine, after: .beginChoosing(process: process), enabling: scan)
        machine = try successor(of: machine, after: scan, enabling: scan)
        machine = try successor(of: machine, after: scan, enabling: scan)
        try machine.step(scan)
        machine = try successor(of: machine, after: choose, enabling: finish)
        #expect(machine.state.numbers[process] == 1)
        machine = try successor(of: machine, after: finish, enabling: select)
        machine = try successor(of: machine, after: select, enabling: wait)
        try machine.step(wait)

        if process == 2 {
            #expect(try machine.isEnabled(critical))
            #expect(try !machine.isEnabled(select))
        } else {
            #expect(try machine.isEnabled(select))
            #expect(try !machine.isEnabled(critical))
        }
    }

    private func successor(of machine: Machine, after action: Machine.Action, enabling next: Machine.Action) throws -> Machine {
        try #require(try machine.successors().first { edge in
            guard edge.action == action else { return false }
            return try edge.machine.isEnabled(next)
        }).machine
    }
}
