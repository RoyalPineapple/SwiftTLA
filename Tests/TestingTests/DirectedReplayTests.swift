@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

extension RecordedTurn {
    // Preserve the actual binding so a missing site or choice cannot invalidate an unrelated step.
    func replacingEvents(_ replacement: Events) -> RecordedTurn {
        RecordedTurn(events: replacement, call: call, state: state, configuration: configuration,
                     choice: choice, inside: inside, emitted: emitted, reply: reply)
    }
}

func expectTurnMismatch(at index: Int, _ replay: () throws -> Void) throws {
    do {
        try replay()
        Issue.record("Replay accepted a changed message")
    } catch CounterexampleReplayError.turnMismatch(let step) {
        #expect(step == index)
    }
}

struct DirectedReplayTests {
    @Test("The two implicit Store processes reject exchanged recipients and results at queue and delivery boundaries")
    func addressedReplay() async throws {
        let report = try await #check(Store.self)
        let machine = try _CheckedSubject<Store>(configuredWith: .init())
        for winner in ["checkoutWins", "warehouseWins"] {
            let witness = try #require(report.witnesses[winner])
            let turns = witness.steps.compactMap(\.turn)
            let property = try #require(_CheckedSubject<Store>.Property.allCases.first {
                _CheckedSubject<Store>.formalPropertyNames[$0] == winner
            })
            try type(of: machine).verify(initial: [machine], property: property, turns: turns)

            for index in turns.indices where turns[index].events.delivered.contains(where: { $0.sender == "inventory" }) {
                let script = try #require(turns[index].choice)
                #expect(script.taken.isEmpty && script.inside == turns[index].inside)
                var missing = turns
                missing[index].choice = nil
                try expectTurnMismatch(at: index) {
                    try type(of: machine).verify(initial: [machine], property: property, turns: missing)
                }
            }

            let replies = turns.flatMap(\.events.delivered).filter { $0.sender == "inventory" }
            try #require(replies.count == 2)
            let expected = winner == "checkoutWins" ? ["checkout", "warehouse"] : ["warehouse", "checkout"]
            #expect(replies.map(\.receiver) == expected)
            #expect(replies.map(\.arguments) == [[.bool(true)], [.bool(false)]])
            for reply in replies {
                let address = try #require(reply.address)
                let checkout = reply.receiver == "checkout"
                #expect(address.path == [reply.receiver])
                #expect(address.hops.map(\.requirement) == ["inventory"])
                #expect(address.service == "inventory")
                #expect(address.operation == (checkout ? "reserve" : "remove"))
                #expect(address.process == (checkout ? "buy" : "reportDamage"))
                #expect(address.site == 0)
                #expect(address.family == nil)
                #expect(address.copy == nil)
                #expect(!address.retired)
            }

            // Swapping both results preserves the aggregate of one successful
            // allocation. Swapping both recipients preserves the two recipients.
            // Neither mutation may be accepted as evidence for the actual turns.
            for swapRecipients in [false, true] {
                func swapped(_ message: RecordedTurn.Message) throws -> RecordedTurn.Message {
                    guard message.sender == "inventory" else { return message }
                    let other = try #require(replies.first { $0.receiver != message.receiver })
                    return .init(sender: message.sender,
                                 receiver: swapRecipients ? other.receiver : message.receiver,
                                 effect: message.effect,
                                 arguments: swapRecipients ? message.arguments : other.arguments,
                                 address: swapRecipients ? other.address : message.address,
                                 text: swapRecipients ? message.text : other.text)
                }
                func changed(queued: Bool, pending: Bool, delivered: Bool) throws -> [RecordedTurn] {
                    try turns.map { turn in
                        var events = turn.events
                        if queued { events.queued = try events.queued.map(swapped) }
                        if pending { events.pending = try events.pending.map(swapped) }
                        if delivered { events.delivered = try events.delivered.map(swapped) }
                        return turn.replacingEvents(events)
                    }
                }
                let changedDelivery = try changed(queued: false, pending: false, delivered: true)
                let changedReplies = changedDelivery.flatMap(\.events.delivered).filter { $0.sender == "inventory" }
                #expect(Set(changedReplies.map(\.receiver)) == Set(replies.map(\.receiver)))
                #expect(Set(changedReplies.map(\.arguments)) == Set(replies.map(\.arguments)))
                #expect(changedReplies != replies)
                let firstDelivery = try #require(turns.indices.first { changedDelivery[$0].events != turns[$0].events })
                try expectTurnMismatch(at: firstDelivery) {
                    try type(of: machine).verify(initial: [machine], property: property, turns: changedDelivery)
                }

                // Isolate each earlier boundary. Keep delivered messages and
                // all projected states unchanged so only recorded queue evidence differs.
                for (queued, pending) in [(true, false), (false, true)] {
                    let tampered = try changed(queued: queued, pending: pending, delivered: false)
                    let firstChange = try #require(tampered.indices.first { tampered[$0].events != turns[$0].events })
                    #expect(tampered[firstChange].events.delivered == turns[firstChange].events.delivered)
                    try expectTurnMismatch(at: firstChange) {
                        try type(of: machine).verify(initial: [machine], property: property, turns: tampered)
                    }
                }
            }
        }
    }
}
