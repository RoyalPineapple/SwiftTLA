import PortTestScope
import PortRegistry
import SwiftTLA
import Testing
@testable import UpstreamPorts

@Suite(PublishedPortsScope())
struct MultiPaxosSMRProcessCorpusTests {
    @Test("Small replays a write then a read and completes the three replica positions")
    func commitsWriteAndRead() throws {
        let scenario = try MultiPaxosSMRChecks.small.request
        let starts = try scenario.initialMachines()
        try #require(starts.count == 1)
        var machine = try #require(starts.first)
        let pc = try #require(TLAStateProjection.Token(validating: "position"))
        let initial = try machine.formalProjection(of: machine.snapshot)
        #expect(initial.entries.map(\.token.description) == ["msgs", "node", "observed", "pending", "position"])
        let first = try machine.formalCall(for: .rloop(process: .s1))
        #expect(first.name == "rloop")
        #expect(first.arguments == [MultiPaxosSMRModel.Atom.s1.tlaValue])

        let candidates = try machine.successors()
        #expect(candidates.count == 6)
        #expect(Set(candidates.map(\.action)) == [.rloop(process: .s1), .rloop(process: .s2), .rloop(process: .s3)])
        var ambiguous = machine
        #expect(throws: GeneratedMachineError.ambiguousAction) { try ambiguous._step(.rloop(process: .s1)) }
        #expect(ambiguous.snapshot == machine.snapshot)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(
            reason: "\(MultiPaxosSMRModel.Action.rloop(process: .s1)) is a step inside the model, not an input")) { try ambiguous.send(.rloop(process: .s1)) }
        #expect(ambiguous.snapshot == machine.snapshot)

        try advance(&machine, .s1) { $0.node[.s1].leader == .atom(.s1) && $0.node[.s1].balMaxKnown == 1 }
        try advance(&machine, .s2) { $0.node[.s2].leader == .atom(.s1) && $0.node[.s2].balMaxKnown == 1 }
        try advance(&machine, .s1) { $0.node[.s1].balPrepared == 1 }
        try advance(&machine, .s1) { $0.node[.s1].insts[0].cmd == .atom(.w1) }
        try advance(&machine, .s2) { $0.node[.s2].insts[0].cmd == .atom(.w1) }
        try advance(&machine, .s1) { $0.node[.s1].commitUpTo == 1 }
        try advance(&machine, .s1) { $0.node[.s1].insts[1].cmd == .atom(.r1) }
        try advance(&machine, .s2) { $0.node[.s2].insts[1].cmd == .atom(.r1) }
        try advance(&machine, .s1) { $0.node[.s1].commitUpTo == 2 }
        #expect(machine.pending.isEmpty)
        #expect(machine.observed == [
            .request(cmd: .w1), .ack(cmd: .w1, val: .noValue),
            .request(cmd: .r1), .ack(cmd: .r1, val: .atom(.w1))
        ])

        let committed = machine
        let replicas = [MultiPaxosSMRModel.Atom.s1, .s2, .s3]
        var positions = Dictionary(uniqueKeysWithValues: replicas.map { ($0.tlaValue, TLAValue.string("rloop")) })
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: pc) == .function(positions))
        for replica in replicas {
            let before = machine
            try machine.step(.rloop(process: replica))
            #expect(machine != before)
            #expect(machine.messages == committed.messages)
            #expect(machine.node == committed.node)
            #expect(machine.pending == committed.pending)
            #expect(machine.observed == committed.observed)
            positions[replica.tlaValue] = .string("Done")
            let completed = try machine.formalProjection(of: machine.snapshot)
            #expect(completed.value(for: pc) == .function(positions))
        }
        let enabled = try machine.enabledActions()
        #expect(enabled.count == 1)
        let terminal = try #require(enabled.first)
        #expect(try machine.formalCall(for: terminal).name == "Terminating")
        let completedSnapshot = machine.snapshot
        try machine.step(terminal)
        #expect(machine.snapshot == completedSnapshot)
    }

    private func advance(
        _ machine: inout MultiPaxosSMRModel,
        _ replica: MultiPaxosSMRModel.Atom,
        matching predicate: (MultiPaxosSMRModel) -> Bool
    ) throws {
        let matched = try machine.successors().filter { $0.action == .rloop(process: replica) && predicate($0.machine) }
        try #require(matched.count == 1)
        machine = try #require(matched.first).machine
    }
}
