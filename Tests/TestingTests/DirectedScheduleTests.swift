@testable import SwiftTLA
import Testing

/// A capacity-two FIFO admits either caller first. The first request takes the
/// last unit. Returning a result and resuming its caller are separate transitions.
struct DirectedScheduleTests {
    private struct Edge<Action: Hashable>: Hashable {
        let start: SystemSnapshot
        let label: Action
        let end: SystemSnapshot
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
        try compare(Store.Machine.self, callers: ["checkout", "warehouse"]) {
            [Client($0.checkout.answered, $0.checkout.reserved), Client($0.warehouse.answered, $0.warehouse.removed)]
        }
        try compare(MixedStore.Machine.self, callers: ["checkout", "warehouse"]) {
            [Client($0.checkout.answered, $0.checkout.reserved), Client($0.warehouse.answered, $0.warehouse.removed)]
        }
        try compare(TwoCounters.Machine.self, callers: ["first", "second"]) {
            [Client($0.first.answered, $0.first.reserved), Client($0.second.answered, $0.second.reserved)]
        }
    }

    private func compare<Spec: SystemSpecification>(
        _ machine: SystemMachine<Spec>.Type, callers: [String], observe: (Spec.Model) -> [Client]
    ) throws where Spec.Configuration == EmptyModelConfiguration {
        typealias M = SystemMachine<Spec>
        let root = try M.makeMachine()
        var states = Set<SystemSnapshot>()
        var edges = Set<Edge<Spec.Action>>()
        var histories = 0, loserFirst = 0
        var winners = Set<String>()
        func walk(_ current: M, _ accepted: [String], _ returned: [String], _ resumed: [String], _ depth: Int) throws {
            try #require(depth <= 8)
            states.insert(current.snapshot)
            let before = try observe(current._systemModel())
            var context = CheckingContext(registers: M.CheckingRegisters())
            let steps = try current.steps(checking: &context)
            if steps.isEmpty {
                try #require(depth == 8 && accepted.count == 2 && resumed.count == 2)
                #expect(returned == accepted)
                #expect(Set(accepted) == Set(callers))
                #expect(before.allSatisfy(\.answered))
                #expect(before.map(\.accepted) == callers.map { $0 == accepted.first })
                histories += 1
                winners.insert(accepted[0])
                if resumed[0] != accepted[0] { loserFirst += 1 }
            }
            for step in steps {
                edges.insert(Edge(start: current.snapshot, label: step.action, end: step.machine.snapshot))
                let turn = try #require(step.machine._recordedTurn(step.action, from: current.snapshot, to: step.machine.snapshot))
                var requests = accepted, answers = returned, completions = resumed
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
                try walk(step.machine, requests, answers, completions, depth + 1)
            }
        }
        try walk(root, [], [], [], 0)
        #expect(states.count == 31)
        #expect(edges.count == 44)
        #expect(histories == 38)
        #expect(loserFirst == 10)
        #expect(winners == Set(callers))
    }
}
