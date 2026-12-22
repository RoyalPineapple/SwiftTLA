import SwiftTLA
import Testing

struct SwiftActionSpellingTests {
    @Test func swiftSpellingsRetainDistinctActionsAndFormalNames() throws {
        typealias Machine = SwiftActionSpellingModel.Machine
        let initial = try Machine.makeMachine()
        let successors = try initial.successors()
        let actions: [Machine.Action] = [.café, .caf_, .`switch`]
        #expect(Set(actions).count == 3)
        #expect(successors.map(\.action) == actions)
        #expect(successors.map(\.machine.state.value) == [1, 2, 3])
        let formal = try successors.map { try initial.formalCall(for: $0.action) }
        #expect(formal == [
            FormalActionCall(name: "Drink", arguments: []),
            FormalActionCall(name: "Other", arguments: []),
            FormalActionCall(name: "Switch", arguments: [])
        ])
        for successor in successors {
            var stepped = initial
            try stepped.step(successor.action)
            #expect(stepped.snapshot == successor.machine.snapshot)
            var sent = initial
            try sent.send(successor.action)
            #expect(sent.snapshot == successor.machine.snapshot)
        }
        #expect(initial.state.value == 0)
    }

    @Test func eachSpellingReplaysItsOwnCounterexample() throws {
        typealias Machine = SwiftActionSpellingModel.Machine
        let initial = try Machine.makeMachine()
        let cases: [(Machine.Property, Machine.Action, Int)] = [
            (.NoDrink, .café, 1), (.NoOther, .caf_, 2), (.NoSwitch, .`switch`, 3)
        ]
        for (property, action, value) in cases {
            let report = try initial.checkReport(properties: [property], checkDeadlock: false, maximumStates: 4)
            guard case .counterexample(let witness) = report.outcome else {
                Issue.record("Expected the assigned value to violate \(property)")
                continue
            }
            #expect(witness.violations == [.invariant(property)])
            #expect(witness.trace.map(\.action) == [nil, action])
            #expect(witness.trace.map(\.state.state.value) == [0, value])
            let arrival = try #require(witness.trace.last?.state)
            #expect(try initial.replay(witness).snapshot == arrival)
            #expect(try witness.replay(from: initial).machine.snapshot == arrival)
        }
    }
}
