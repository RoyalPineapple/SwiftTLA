@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct ConfiguredWriterTests {
    private typealias Machine = BenchmarkProtocolRoot.Machine

    private struct Taken {
        let machine: Machine
        let turn: RecordedTurn
    }

    private func take(_ machine: Machine, matching: (Taken) throws -> Bool) throws -> Taken {
        var context = CheckingContext(registers: Machine.CheckingRegisters())
        var matches: [Taken] = []
        for step in try machine.steps(checking: &context) {
            let recorded = try step.machine._recordedTurn(step.action, from: machine.snapshot, to: step.machine.snapshot)
            let turn = try #require(recorded)
            let candidate = Taken(machine: step.machine, turn: turn)
            if try matching(candidate) { matches.append(candidate) }
        }
        try #require(matches.count == 1)
        return try #require(matches.first)
    }

    private func journal(_ machine: Machine) throws -> BenchmarkProtocolJournal.Machine {
        let index = try #require(BenchmarkProtocolRoot._SwiftTLASystem.members.firstIndex { $0.role == "journal" })
        return try machine.snapshot.members[index].machine(as: BenchmarkProtocolJournal.Machine.self)
    }

    private func expectWriters(_ machine: Machine, left: Int, right: Int) throws {
        let model = try machine._systemModel()
        #expect(model.left.symbol == 0 && model.right.symbol == 1)
        #expect(model.left.first == left && model.right.first == right)
    }

    private func request(_ machine: Machine, caller: String, symbol: Int) throws -> Taken {
        let sent = try take(machine) { candidate in
            candidate.turn.events.queued.contains { $0.receiver == "journal" && $0.sender == caller }
        }
        let message = try #require(sent.turn.events.queued.first)
        #expect(message.effect == "append")
        #expect(message.arguments == [.int(symbol)])
        #expect(message.address?.caller == caller)
        #expect(message.address?.operation == "append")
        return sent
    }

    private func service(_ machine: Machine, request: RecordedTurn.Message, history: Int) throws -> Taken {
        let serviced = try take(machine) { $0.turn.events.delivered == [request] }
        let reply = try #require(serviced.turn.events.queued.first)
        #expect(serviced.turn.events.queued.count == 1)
        #expect(reply.sender == "journal" && reply.receiver == request.sender)
        #expect(reply.arguments == [.int(history)])
        #expect(reply.address == request.address)
        let stock = try journal(serviced.machine)
        #expect(stock.state.history == history)
        return serviced
    }

    @Test("Configured owned writers retain distinct symbols through a single shared journal in either order",
          arguments: [false, true])
    func configuredInitialAndDirectedReplies(rightFirst: Bool) throws {
        let starts = try Machine.initialMachines(configuration: .init(depth: 6))
        try #require(starts.count == 1)
        let root = try #require(starts.first)
        #expect(root.configuration.depth == 6)
        #expect(Machine.capacities == [2, 2])
        try expectWriters(root, left: 0, right: 0)
        let initialJournal = try journal(root)
        #expect(initialJournal.configuration.depth == 6)
        #expect(initialJournal.state.history == 1 && initialJournal.state.length == 0)

        let first = rightFirst ? "right" : "left"
        let second = rightFirst ? "left" : "right"
        let firstSymbol = rightFirst ? 1 : 0
        let secondSymbol = rightFirst ? 0 : 1
        let firstSent = try request(root, caller: first, symbol: firstSymbol)
        let secondSent = try request(firstSent.machine, caller: second, symbol: secondSymbol)
        let firstRequest = try #require(firstSent.turn.events.queued.first)
        let secondRequest = try #require(secondSent.turn.events.queued.first)
        #expect(secondSent.turn.events.pending == [firstRequest, secondRequest])
        #expect(firstRequest.address != secondRequest.address)
        try expectWriters(secondSent.machine, left: 0, right: 0)

        let firstHistory = 2 + firstSymbol
        let secondHistory = firstHistory * 2 + secondSymbol
        let firstServiced = try service(secondSent.machine, request: firstRequest, history: firstHistory)
        let secondServiced = try service(firstServiced.machine, request: secondRequest, history: secondHistory)
        let firstReply = try #require(firstServiced.turn.events.queued.first)
        let secondReply = try #require(secondServiced.turn.events.queued.first)
        #expect(secondServiced.turn.events.pending == [firstReply, secondReply])
        let afterService = try journal(secondServiced.machine)
        #expect(afterService.state.length == 2)
        try expectWriters(secondServiced.machine, left: 0, right: 0)

        let firstReturned = try take(secondServiced.machine) { $0.turn.events.delivered == [firstReply] }
        let secondReturned = try take(firstReturned.machine) { $0.turn.events.delivered == [secondReply] }
        #expect(secondReturned.turn.events.pending.isEmpty)
        try expectWriters(secondReturned.machine, left: 0, right: 0)

        let initialModel = try root._systemModel()
        let awaitingResume = try secondReturned.machine._systemModel()
        #expect(awaitingResume.left.position != initialModel.left.position)
        #expect(awaitingResume.right.position != initialModel.right.position)
        let stored = try secondReturned.machine._systemStored(awaitingResume)
        #expect(stored.snapshot == secondReturned.machine.snapshot)

        // The continuations consume the returned result, and may enqueue their
        // next request in the same turn. Verify which actual writer resumed.
        let leftExpected = rightFirst ? secondHistory : firstHistory
        let rightExpected = rightFirst ? firstHistory : secondHistory
        let leftResumed = try take(stored) {
            let model = try $0.machine._systemModel()
            return model.left.first == leftExpected && model.right.first == 0
        }
        let rightResumed = try take(leftResumed.machine) {
            let model = try $0.machine._systemModel()
            return model.left.first == leftExpected && model.right.first == rightExpected
        }
        try expectWriters(rightResumed.machine, left: leftExpected, right: rightExpected)
        let retained = try journal(rightResumed.machine)
        #expect(retained.state.history == secondHistory && retained.state.length == 2)
    }
}
