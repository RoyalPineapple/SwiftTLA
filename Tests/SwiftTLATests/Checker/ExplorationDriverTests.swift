import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct ExplorationDriverTests {
    private typealias Probe = ExplorationDriverProbe

    private struct Step: Equatable {
        let action: Probe.Action?
        let target: Probe.Snapshot
    }

    private enum Event: Equatable, Sendable {
        case state(Int, Probe.Snapshot, Bool, Int?, Probe.Action?)
        case edge(Int, Probe.Action, Int)
        case invariantFailure(Probe.Property, Probe.Snapshot, Int?, Probe.Action?)
        case reachability(Probe.Property, Probe.Snapshot, Int?, Probe.Action?)
        case deadlock(Int)
        case evaluationFailure

        init(_ event: MachineValidationEvent<Probe>) {
            switch event {
            case .state(let id, let snapshot, let initial, let predecessor, let action):
                self = .state(id, snapshot, initial, predecessor, action)
            case .edge(let source, let action, let target): self = .edge(source, action, target)
            case .invariantFailure(let property, let snapshot, let predecessor, let action):
                self = .invariantFailure(property, snapshot, predecessor, action)
            case .reachability(let property, let snapshot, let predecessor, let action):
                self = .reachability(property, snapshot, predecessor, action)
            case .deadlock(let state): self = .deadlock(state)
            case .evaluationFailure: self = .evaluationFailure
            case .temporalSafetyProbeFailure: preconditionFailure("No temporal properties are selected by this fixture")
            }
        }
    }

    @Test("multiple starts, duplicated arrivals and revisits consume only distinct state slots", arguments: [2, 3])
    func budgetsDistinctStatesAcrossStartsAndRevisits(maximumStates: Int) throws {
        let first = Probe(snapshot: .root, includesReturn: true)
        let second = Probe(snapshot: .middle, includesReturn: true)
        let initial = [first, second, first]
        var observed: [Event] = []
        func run() throws -> MachineValidationSummary<Probe.Property> {
            try CheckerRun.run(initialMachines: initial, maximumStates: maximumStates,
                checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) {
                observed.append(Event($0))
            }
        }

        let prefix: [Event] = [
            .state(0, .root, true, nil, nil),
            .state(1, .middle, true, nil, nil),
            .edge(0, .advance, 1),
            .edge(0, .advance, 1)
        ]
        if maximumStates == 2 {
            #expect(throws: ExplorationError.stateLimitExceeded(2)) { try run() }
            #expect(observed == prefix)
        } else {
            let result = try run()
            #expect(result.completion == .exhausted)
            #expect(result.initialStates == 2 && result.states == 3 && result.edges == 4)
            #expect(result.maximumLevel == 2)
            #expect(result.timing.successorCalls == 3)
            #expect(observed == prefix + [
                .state(2, .terminal, false, 1, .finish),
                .edge(1, .finish, 2), .edge(1, .returnToRoot, 0), .deadlock(2)
            ])
        }
    }

    @Test("cancelling after a retained edge does not certify the unexplored frontier")
    func cancellationAfterRetainedEdge() async throws {
        let task = Task {
            let first = Probe(snapshot: .root, includesReturn: true)
            var observed: [Event] = []
            do {
                _ = try CheckerRun.run(initialMachines: [first], maximumStates: 3,
                    checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { event in
                    observed.append(Event(event))
                    if observed.count == 3 { withUnsafeCurrentTask { $0?.cancel() } }
                }
                Issue.record("Cancellation must terminate the check before reporting exhaustion")
            } catch is CancellationError {
                return observed
            }
            return observed
        }
        let observed = try await task.value
        #expect(observed == [
            .state(0, .root, true, nil, nil),
            .state(1, .middle, false, 0, .advance),
            .edge(0, .advance, 1), .edge(0, .advance, 1)
        ])
    }

    @Test("the driver preserves callback multiplicity and uses only reported edges", arguments: [true, false])
    func retainsCallbackEdges(includesReturn: Bool) throws {
        let initial = Probe(snapshot: .root, includesReturn: includesReturn)
        let checks = ModelChecks<Probe.Property>(properties: [.allowed, .reachedTerminal])
        // The known-target back edge arrives after the third and last state fits in the budget.
        let maximumStates = 3
        let liveSearch = ReachabilityGraph<Probe>.search([initial], maximumStates: maximumStates)
        var observed: [Event] = []
        var summary: MachineValidationSummary<Probe.Property>?
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: maximumStates,
            checking: checks, behavior: .specification, fairness: nil) { checking, stop, goal, fairness, retaining, observe in
                let result = try liveSearch(checking, stop, goal, fairness, retaining) { observation in
                    observed.append(Event(observation.event))
                    try observe(observation)
                }
                summary = result.summary
                return result
            }

        var expected: [Event] = [
            .state(0, .root, true, nil, nil),
            .state(1, .middle, false, 0, .advance),
            .edge(0, .advance, 1),
            .edge(0, .advance, 1),
            .invariantFailure(.allowed, .outside, 0, .reject),
            .reachability(.reachedTerminal, .terminal, 1, .finish),
            .state(2, .terminal, false, 1, .finish),
            .edge(1, .finish, 2)
        ]
        if includesReturn { expected.append(.edge(1, .returnToRoot, 0)) }
        expected.append(.deadlock(2))
        #expect(observed == expected)

        let completed = try #require(summary)
        #expect(completed.completion == .exhausted)
        #expect(completed.states == 3 && completed.edges == (includesReturn ? 4 : 3))
        #expect(completed.initialStates == 1 && completed.maximumLevel == 3)
        #expect(completed.timing.successorCalls == 3)
        #expect(completed.violatedInvariants == [.allowed])
        #expect(completed.reachedProperties == [.reachedTerminal])

        let graphEdges = graph.transitions.mapValues { $0.map { Step(action: $0.action, target: $0.target) } }
        var fromMiddle = [Step(action: .finish, target: .terminal)]
        if includesReturn { fromMiddle.append(Step(action: .returnToRoot, target: .root)) }
        #expect(graphEdges == [
            .root: [Step(action: .advance, target: .middle), Step(action: .advance, target: .middle)],
            .middle: fromMiddle,
            .terminal: []
        ])
        #expect(graph.initialStates == [.root])
        #expect(graph.deadlockedStates == [.terminal])
        #expect(graph.safetyViolations == [.outside: [.invariant(.allowed)], .terminal: [.deadlock]])
        #expect(graph.reachabilityResults == [.reachedTerminal: .reached(.terminal)])
        let boundary = try graph.trace(to: .outside).map { Step(action: $0.action, target: $0.state) }
        #expect(boundary == [Step(action: nil, target: .root), Step(action: .reject, target: .outside)])
    }
}
