import SwiftTLA
import Testing

struct EntryBalanceTests {
    // Committed balances from the 24 Action edges of RefIngress, indexed by amount.
    // 3 is in the external domain but fails the receiver's own guard. 1 and 5 do the opposite.
    private let external = [5, 5, 3, 5, 1, 5]
    private let internalCall = [5, 4, 3, 5, 1, 0]

    private func refusal(_ amount: Int) -> GeneratedMachineError {
        .noMatchingSuccessor(reason: amount == 3 ? "amount refused" : "amount is not one of its @In values")
    }

    // Returning false here asks the caller to run the same input again to find its refusal reason.
    @Test(arguments: 0...5)
    func quietInputFinishesInOneRun(_ amount: Int) throws {
        var machine = try EntryBalance.Machine.makeMachine()
        let input = EntryBalance.Machine.Action.debit(amount: amount)
        var committed = 0
        var balances: [Int] = []
        func run() throws -> Bool {
            try machine._liveRunOnModel(input, everyStep: true, guarded: true, committed: &committed) { _, after in
                balances.append(after.state.balance)
            }
        }
        if external[amount] == 5 {
            #expect(throws: refusal(amount)) { try run() }
            #expect(committed == 0)
            #expect(balances.isEmpty)
        } else {
            let handled = try run()
            #expect(handled)
            #expect(committed == 1)
            #expect(balances == [external[amount]])
        }
        #expect(machine.state.balance == external[amount])
    }

    @Test(arguments: 0...5)
    func externalDomainAndValueGuard(_ amount: Int) async throws {
        let actor = try await EntryBalance.Machine.Actor()
        let input = EntryBalance.Machine.Action.debit(amount: amount)
        if !(2...4).contains(amount) {
            await #expect(throws: MachineActorError.outOfDomain) { try await actor.send(input) }
        } else if amount == 3 {
            await #expect(throws: refusal(amount)) { try await actor.send(input) }
        } else {
            try await actor.send(input)
        }
        let after = await actor.state
        #expect(after.balance == external[amount])

        var machine = try EntryBalance.Machine.makeMachine()
        if external[amount] == 5 {
            #expect(throws: refusal(amount)) { try machine.send(input) }
        } else {
            try machine.send(input)
        }
        #expect(machine.state.balance == external[amount])

        // Exercise the receiving end of a directed request separately from its transport.
        var receiver = EntryBalance()
        let result = receiver._answer(input)
        #expect((result != nil) == (internalCall[amount] != 5))
        #expect(receiver.balance == internalCall[amount])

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
