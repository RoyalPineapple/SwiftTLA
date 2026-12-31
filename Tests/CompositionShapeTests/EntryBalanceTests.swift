@testable import SwiftTLA
import Testing

struct EntryBalanceTests {
    // Committed balances from the 24 Action edges of RefIngress, indexed by amount.
    // 3 is in the external domain but fails the receiver's own guard. 1 and 5 do the opposite.
    private let external = [5, 5, 3, 5, 1, 5]
    private let internalCall = [5, 4, 3, 5, 1, 0]

    private func refusal(_ amount: Int) -> GeneratedMachineError {
        .noMatchingSuccessor(reason: amount == 3 ? "amount refused" : "amount is not one of its @In values")
    }

    @Test("An enabled internal debit cannot bypass the external domain on the same row", arguments: [4, 5])
    func rawDebitBeforeAdmission(_ amount: Int) throws {
        let machine = try EntryBalance(configuredWith: .init())
        let input = EntryBalance.Action.debit(amount: amount)
        // Supply a member row explicitly. This leaf has no claims that would
        // otherwise ask the checker to retain its early enabledness reads.
        let row = LeafSource(machine: machine, order: .member)
        let refusals = RefusalReasons()
        let query = _AuthoredCursor.Query(binding: .owned(row), refusals: refusals)
        var offers: [Int] = []
        func raw() throws -> Bool {
            try _AuthoredCursor.enabled(on: machine, for: input, query: query) { cursor, accept in
                try _forEachAuthoredSuccessor(of: machine, resuming: cursor, { next, choices, assertions in
                    _ = try next.step(.debit(amount: amount), _swiftTLAChoices: choices, _swiftTLAAssertions: assertions)
                }, { next, choices in
                    offers.append(next.balance)
                    try accept(next, nil, choices)
                })
            }
        }
        try #require(try raw())
        let enabled = try machine._bindingEnabled(input, query: query)
        #expect(enabled == (amount == 4))
        if amount == 5 { #expect(refusals.reason == "amount is not one of its @In values") }

        var attempts: [EntryBalance.Action] = []
        var admitted: [Int] = []
        try machine.visitOutcomes(for: input, resuming: .init(collecting: row)) { event in
            switch event {
            case .attempt(let action): attempts.append(action)
            case .step(let step): admitted.append(step.successor.balance)
            case .capacityRejected: Issue.record("A debit needs no wire capacity")
            }
            return true
        }
        #expect(attempts == [input])
        #expect(admitted == (amount == 4 ? [1] : []))
        #expect(try raw())
        #expect(offers == [internalCall[amount]])
        #expect(machine.balance == 5)
    }

    @Test(arguments: 0...5)
    func quietInputFinishesInOneRun(_ amount: Int) throws {
        var machine = try EntryBalance(configuredWith: .init())
        let input = EntryBalance.Action.debit(amount: amount)
        var schedule = _TurnOrder()
        var balances: [Int] = []
        func run() throws {
            try MachineRun.run(&machine, input: input, schedule: &schedule, everyStep: true) { _, after in
                balances.append(after.balance)
            }
        }
        if external[amount] == 5 {
            #expect(throws: refusal(amount)) { try run() }
            #expect(!schedule.execution.hasCommitted)
            #expect(balances.isEmpty)
        } else {
            try run()
            #expect(schedule.execution.inputCommitted && schedule.execution.committed == 0)
            #expect(balances == [external[amount]])
        }
        #expect(machine.balance == external[amount])
    }

    @Test(arguments: 0...5)
    func externalDomainAndValueGuard(_ amount: Int) async throws {
        let actor = try await EntryBalance.Actor()
        let input = EntryBalance.Action.debit(amount: amount)
        if !(2...4).contains(amount) {
            await #expect(throws: MachineActorError.outOfDomain) { try await actor.send(input) }
        } else if amount == 3 {
            await #expect(throws: refusal(amount)) { try await actor.send(input) }
        } else {
            try await actor.send(input)
        }
        let after = await actor.state
        #expect(after.balance == external[amount])

        var machine = try EntryBalance(configuredWith: .init())
        if external[amount] == 5 {
            #expect(throws: refusal(amount)) { try machine.send(input) }
        } else {
            try machine.send(input)
        }
        #expect(machine.balance == external[amount])

        // Exercise the receiving end of a directed request separately from its transport.
        let root = EntryBalance()
        var sample = root
        if internalCall[amount] == 5 {
            #expect(throws: Refusal(reason: "amount refused")) { try sample.step(.debit(amount: amount)) }
        } else {
            let reply = try sample.step(.debit(amount: amount))
            switch reply {
            case .debit(let balance): #expect(balance == internalCall[amount])
            }
        }
        #expect(sample.balance == internalCall[amount])
        #expect(root.balance == 5)
    }
}
