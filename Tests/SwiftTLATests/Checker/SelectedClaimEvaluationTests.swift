import SwiftTLA
import SwiftTLAMacros
import ModelRunSupport
import Testing

/// A check runs the author's claim properties, so it must run only the claims it selects: TLC also skips a predicate
/// that the configuration does not name.
struct SelectedClaimEvaluationTests {
    @Test("A check does not evaluate an invariant it does not select")
    func skipsUnselectedInvariant() throws {
        let graph = try ReachabilityGraph(initialMachines: SelectedClaimEvaluationModel.Machine.initialMachines(),
            maximumStates: 10, checking: ModelChecks<SelectedClaimEvaluationModel.Machine.Property>(
                properties: [.bounded], checkDeadlock: false))
        #expect(graph.safetyViolations.isEmpty)
        let rows = graph.transitions
        #expect(rows.keys.map { $0.state.count }.sorted() == [0, 1, 2])
        for (start, steps) in rows {
            let count = start.state.count
            #expect(steps.map { $0.target.state.count } == (count == 2 ? [] : [count + 1]))
        }
    }

    #if os(macOS) || os(Linux)
    @Test("A passing selected invariant cannot mask the next selected invariant dividing by zero")
    func selectedInvariantStops() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let starts = try SelectedClaimEvaluationModel.Machine.initialMachines()
            guard starts.count == 1, starts.first?.state.divisor == 0 else { return }
            try atTrap {
                try ReachabilityGraph(initialMachines: starts,
                    maximumStates: 10, checking: ModelChecks<SelectedClaimEvaluationModel.Machine.Property>(
                        properties: [.bounded, .undefined], checkDeadlock: false))
            }
        })
    }
    #endif
}

/// The count rises to two. `undefined` divides by a divisor that stays zero, so evaluating it stops the process.
@TLAModel
struct SelectedClaimEvaluationModel {
    private(set) var count = 0
    private(set) var divisor = 0

    @Action mutating func advance() throws {
        try #when(count < 2)
        count += 1
    }

    @Invariant var bounded: Bool { count <= 2 }
    @Invariant var undefined: Bool { 1 / divisor == 0 }
}
