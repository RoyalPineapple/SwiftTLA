@testable import CheckFixtures
@testable import SwiftTLA
import Testing

/// A capacity-two FIFO admits either caller first. The first request takes the
/// last unit. Returning a result and resuming its caller are separate transitions.
struct DirectedScheduleTests {
    private struct Edge<Spec: SystemSpecification>: Hashable {
        let start: SystemSnapshot<Spec>
        let label: Spec.Action
        let end: SystemSnapshot<Spec>
    }

    private struct Client: Equatable {
        let answered: Bool
        let accepted: Bool

        init(_ answered: Bool, _ accepted: Bool) {
            self.answered = answered
            self.accepted = accepted
        }
    }

    @Test("Every history preserves the requester's result even when the loser resumes first")
    func allOrders() throws {
        try compare(_CheckedSubject<Store>.self, callers: ["checkout", "warehouse"]) {
            [Client($0.checkout.answered, $0.checkout.reserved), Client($0.warehouse.answered, $0.warehouse.removed)]
        }
        try compare(_CheckedSubject<MixedStore>.self, callers: ["checkout", "warehouse"]) {
            [Client($0.checkout.answered, $0.checkout.reserved), Client($0.warehouse.answered, $0.warehouse.removed)]
        }
        try compare(_CheckedSubject<TwoCounters>.self, callers: ["first", "second"]) {
            [Client($0.first.answered, $0.first.reserved), Client($0.second.answered, $0.second.reserved)]
        }
    }

    private func compare<Spec: SystemSpecification>(
        _ machine: SystemSnapshot<Spec>.Type, callers: [String], observe: (Spec.Model) -> [Client]
    ) throws where Spec.Configuration == EmptyModelConfiguration {
        typealias M = SystemSnapshot<Spec>
        let root = try M(configuredWith: .init())
        var states = Set<M>()
        var edges = Set<Edge<Spec>>()
        var histories = 0, loserFirst = 0
        var winners = Set<String>()
        func walk(_ current: M, _ accepted: [String], _ returned: [String], _ resumed: [String],
                  _ pending: [RecordedTurn.Message], _ depth: Int) throws {
            guard depth <= 8 else {
                Issue.record("Store continued after both clients should have resumed")
                return
            }
            states.insert(current.snapshot)
            let before = try observe(current._systemModel())
            let steps = try current.observedTurns()
            if steps.isEmpty {
                try #require(depth == 8 && accepted.count == 2 && resumed.count == 2)
                #expect(returned == accepted)
                #expect(Set(accepted) == Set(callers))
                let bothAnswered = before.allSatisfy(\.answered)
                #expect(bothAnswered)
                #expect(before.map(\.accepted) == callers.map { $0 == accepted.first })
                histories += 1
                winners.insert(accepted[0])
                if resumed[0] != accepted[0] { loserFirst += 1 }
            }
            for step in steps {
                edges.insert(Edge(start: current.snapshot, label: step.action, end: step.machine.snapshot))
                let recorded = try step.machine._recordedTurn(step.action, from: current.snapshot, to: step.machine.snapshot,
                    receipt: step.receipt)
                let turn = try #require(recorded)
                var requests = accepted, answers = returned, completions = resumed
                var inbox = pending.filter { $0.receiver == "inventory" }
                var outbox = pending.filter { $0.sender == "inventory" }
                try #require(turn.events.delivered.count <= 1 && turn.events.queued.count <= 1)
                if let delivered = turn.events.delivered.first {
                    if delivered.receiver == "inventory" {
                        try #require(inbox.first == delivered)
                        inbox.removeFirst()
                    } else {
                        try #require(outbox.first == delivered)
                        outbox.removeFirst()
                    }
                }
                for message in turn.events.queued {
                    if message.receiver == "inventory" {
                        #expect(callers.contains(message.sender))
                        inbox.append(message)
                    } else {
                        try #require(message.address == turn.events.delivered.first?.address)
                        #expect(message.receiver == turn.events.delivered.first?.sender)
                        #expect(message.arguments == [.bool(accepted.isEmpty)])
                        outbox.append(message)
                    }
                }
                let batch = inbox + outbox
                #expect(turn.events.pending == batch)
                let after = try observe(step.machine._systemModel())
                if let message = turn.events.delivered.first {
                    #expect(after == before)
                    if message.receiver == "inventory" {
                        requests.append(message.sender)
                    } else {
                        try #require(answers.count < accepted.count)
                        #expect(message.receiver == accepted[answers.count])
                        #expect(message.arguments == [.bool(answers.isEmpty)])
                        answers.append(message.receiver)
                    }
                } else if turn.events.queued.isEmpty {
                    let changed = callers.indices.filter { before[$0] != after[$0] }
                    try #require(changed.count == 1)
                    let id = changed[0]
                    #expect(returned.contains(callers[id]))
                    #expect(before[id] == Client(false, false))
                    #expect(after[id] == Client(true, callers[id] == accepted.first))
                    completions.append(callers[id])
                } else {
                    #expect(before == after)
                }
                try walk(step.machine, requests, answers, completions, batch, depth + 1)
            }
        }
        try walk(root, [], [], [], [], 0)
        #expect(states.count == 31)
        #expect(edges.count == 44)
        #expect(histories == 38)
        #expect(loserFirst == 10)
        #expect(winners == Set(callers))
    }
}
