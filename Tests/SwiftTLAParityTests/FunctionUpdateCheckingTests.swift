import Testing
import SwiftTLA
import SwiftTLAMacros

struct FunctionUpdateCheckingTests {
    @Test("typed function updates retain both choices and the complete labeled graph")
    func checksParameterizedUpdates() throws {
        typealias Process = FunctionUpdateMachine.Process
        typealias Phase = FunctionUpdateMachine.Phase
        typealias Action = FunctionUpdateMachine.Action
        typealias Phases = [Process: Phase]

        let initial: Phases = [.first: .initial, .second: .initial]
        let firstDone: Phases = [.first: .done, .second: .initial]
        let secondDone: Phases = [.first: .initial, .second: .done]
        let bothDone: Phases = [.first: .done, .second: .done]

        let machine = try FunctionUpdateMachine.Machine.makeMachine()
        #expect(machine.state.phases == .init(uniqueKeysWithValues: initial.map { ($0.key, $0.value) }))
        #expect(try machine.successors(for: .advance(process: .first)).map(\.state.phases) == [.init(uniqueKeysWithValues: firstDone.map { ($0.key, $0.value) })])
        #expect(try machine.successors(for: .advance(process: .second)).map(\.state.phases) == [.init(uniqueKeysWithValues: secondDone.map { ($0.key, $0.value) })])

        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 10)
        #expect(graph.initialStates.count == 1)
        let states = graph.transitions.keys.map(\.state.phases)
        #expect(states.count == 4)
        for expected in [initial, firstDone, secondDone, bothDone] {
            #expect(states.contains(.init(uniqueKeysWithValues: expected.map { ($0.key, $0.value) })))
        }
        let expectedEdges: [(Phases, Action, Phases)] = [
            (initial, .advance(process: .first), firstDone),
            (initial, .advance(process: .second), secondDone),
            (firstDone, .advance(process: .second), bothDone),
            (secondDone, .advance(process: .first), bothDone)
        ]
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == expectedEdges.count)
        for (source, action, target) in expectedEdges {
            let outgoing = try #require(graph.transitions.first { $0.key.state.phases == .init(uniqueKeysWithValues: source.map { ($0.key, $0.value) }) }?.value)
            #expect(outgoing.contains { $0.action == action && $0.target.state.phases == .init(uniqueKeysWithValues: target.map { ($0.key, $0.value) }) })
        }
        #expect(graph.safetyViolations.count == 1)
        #expect(graph.safetyViolations.first?.key.state.phases == .init(uniqueKeysWithValues: bothDone.map { ($0.key, $0.value) }))
        #expect(graph.safetyViolations.first?.value == [.deadlock])
    }
}

@TLAModel
private enum FunctionUpdateMachine {
    enum Process: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case first, second
        static let finiteValues = allCases
        static var defaultValue: Self { .first }
    }
    enum Phase: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case initial, done
        static let finiteValues = allCases
        static var defaultValue: Self { .initial }
    }

    struct State {
        var phases: FormalDictionary<Process, Phase> = [.first: .initial, .second: .initial]
    }

    enum Action: Hashable, Sendable {
        case advance(process: Process)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FunctionUpdateMachine") { state in
            Do(Action.Label.advance, over: Process.all) { process in
                Guard(state.phases[process] == Phase.initial)
                Assign(state.phases[process], to: Phase.done)
            }
        }
    }
}
