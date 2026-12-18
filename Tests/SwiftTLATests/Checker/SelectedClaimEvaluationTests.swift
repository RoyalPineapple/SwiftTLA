import SwiftTLA
import SwiftTLAMacros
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
    }

    #if os(macOS) || os(Linux)
    @Test("A selected invariant that divides by zero stops the process")
    func selectedInvariantStops() async {
        await #expect(processExitsWith: .failure) {
            // A thrown error returns normally, so only a stop of the process fails the child.
            _ = try? ReachabilityGraph(initialMachines: SelectedClaimEvaluationModel.Machine.initialMachines(),
                maximumStates: 10, checking: ModelChecks<SelectedClaimEvaluationModel.Machine.Property>(
                    properties: [.undefined], checkDeadlock: false))
        }
    }
    #endif
}

/// The count rises to two. `undefined` divides by a divisor that stays zero, so evaluating it stops the process.
@TLAModel
struct SelectedClaimEvaluationModel {
    private(set) var count = 0
    private(set) var divisor = 0

    @Action mutating func advance() throws {
        try require(count < 2)
        count += 1
    }

    @Invariant var bounded: Bool { count <= 2 }
    @Invariant var undefined: Bool { 1 / divisor == 0 }
}
