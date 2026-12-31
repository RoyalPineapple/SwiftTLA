import UpstreamPorts
import PortRegistry
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import UpstreamParity

struct BoulangerCorpusExecutionTests {
    private typealias Machine = BoulangerModel

    @Test("configured Boulanger dispatch retains all process and ambiguous successors")
    func nativeProcessControl() throws {
        let scenario = BoulangerChecks.mcBoulanger.request
        let initial = try scenario.initialMachines()
        #expect(initial.count == 1)
        var machine = try #require(initial.first)
        #expect(machine.numbers == TotalMap([1: 0, 2: 0, 3: 0]))
        #expect(machine.choosing == TotalMap([1: false, 2: false, 3: false]))
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(Set(BoulangerModel.Property.allCases) == [.TypeOK, .Inv, .MutualExclusion])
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
        var streamed: [BoulangerModel] = []
        let found = try machine.visitSuccessors { action, successor in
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
        #expect(machine.numbers[process] == 1)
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

    @Test("Equal ticket writes and repeated observations remain physical turns")
    func unchangedTicketTurns() throws {
        var machine = try #require(try BoulangerChecks.mcBoulanger.request.initialMachines().first)
        // Both readers see a maximum of zero before either publishes a ticket.
        for id in 1...2 {
            let scan = Machine.Action.findMaximum(process: id)
            try machine.step(.outside(process: id))
            machine = try successor(of: machine, after: .beginChoosing(process: id), enabling: scan)
            for _ in 0..<2 { machine = try successor(of: machine, after: scan, enabling: scan) }
            try machine.step(scan)
        }
        for id in 1...2 {
            let finish = Machine.Action.finishChoosing(process: id)
            machine = try writeTicket(on: machine, process: id, action: .chooseTicket(process: id),
                                      settled: 1, enabling: finish)
            machine = try successor(of: machine, after: finish, enabling: .selectPeer(process: id))
        }

        // Ticket 1 wins the tie for process 1. Process 2 records it once, then may reread it unchanged.
        try machine.step(.selectPeer(process: 2))
        let wait = Machine.Action.waitForTicket(process: 2)
        let unread = machine.snapshot
        try machine.step(wait)
        #expect(machine.snapshot != unread)
        let observed = machine.snapshot
        try machine.step(wait)
        #expect(machine.snapshot == observed)
        try machine.step(.selectPeer(process: 1))
        try machine.step(.criticalSection(process: 1))
        machine = try writeTicket(on: machine, process: 1, action: .releaseTicket(process: 1),
                                  settled: 0, enabling: .outside(process: 1))
        try machine.step(wait)
        #expect(try machine.isEnabled(.criticalSection(process: 2)))
    }

    private func writeTicket(on machine: Machine, process: Int, action: Machine.Action,
                             settled: Int, enabling next: Machine.Action) throws -> Machine {
        var writes: [Machine] = []
        try machine.visitOutcomes(for: action, resuming: nil) { outcome in
            if case .step(let step) = outcome { writes.append(step.successor) }
            return true
        }
        // Raw visits include the boundary value 3, which the state constraint will exclude.
        #expect(writes.map { $0.numbers[process] } == [settled, 0, 1, 2, 3])
        #expect(writes.filter { $0.snapshot == machine.snapshot }.count == 1)
        let successor = try #require(writes.first)
        #expect(try successor.isEnabled(next))
        for retry in writes.dropFirst() { #expect(try retry.isEnabled(action)) }
        return successor
    }

    private func successor(of machine: Machine, after action: Machine.Action, enabling next: Machine.Action) throws -> Machine {
        try #require(try machine.successors().first { edge in
            guard edge.action == action else { return false }
            return try edge.machine.isEnabled(next)
        }).machine
    }
}
