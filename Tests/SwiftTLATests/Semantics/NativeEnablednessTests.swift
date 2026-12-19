import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct NativeEnablednessTests {
    @Test("bound independent steps share enabledness and fairness across configuration, checking, and export")
    func boundSteps() throws {
        let scenario = try #require(BoundStepEnabledness.scenarios().first)
        let graph = try scenario.explore(maximumStates: 10)
        #expect(graph.transitions.count == 4)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.temporalResults[.Finished]?.status == .satisfied)
        let rendered = try compiledFixture(BoundStepEnabledness.self, in: "EnablednessFixtures.swift").render(validation: scenario).tlaBundle.tla
        #expect(rendered.contains("ENABLED"))
        #expect(rendered.contains("WF_count((\\E amount \\in choices : advance(amount)))"))
        #expect(rendered.contains("SF_count(finish)"))
        let configuration = BoundStepEnabledness.Configuration(choices: [])
        let empty = try BoundStepEnabledness.Machine.makeMachine(configuration: configuration)
        #expect(try empty.enabledActions().isEmpty)
        #expect(try empty.violatedInvariants(atLevel: 1).isEmpty)
    }

    @Test("Native action guards evaluate enabledness only when demanded")
    func actionGuards() throws {
        let machine = try GuardedEnabledness.Machine.makeMachine()
        #expect(try machine.successors(for: .blocked).isEmpty)
        let next = try machine.successors(for: .guardedStay)
        #expect(next.count == 1)
        #expect(next.first?.state == machine.state)
    }

    @Test("State predicates preserve short-circuit enabledness")
    func statePredicates() throws {
        let machine = try GuardedEnabledness.Machine.makeMachine()
        #expect(try machine.satisfiesStateConstraint())
        #expect(try machine.violatedInvariants(checking: [.guardedInvariant], atLevel: 1).isEmpty)
        #expect(try machine.matchedReachabilityProperties(checking: [.guardedReachable]) == [.guardedReachable])
        let rendered = try compiledFixture(GuardedEnabledness.self, in: "EnablednessFixtures.swift").render().tlaBundle.root.tla
        #expect(rendered.contains("IF (count > 0) THEN (ENABLED divide) ELSE FALSE"))
    }
}

// `divide` divides by zero from the first state: the author's method stops the program, as it does in the app.
// Each check runs in a child process. A thrown error returns normally, so only a stop of the process fails the child.
#if os(macOS) || os(Linux)
extension NativeEnablednessTests {
    @Test("the action that divides by zero stops the process when it is asked for its successors")
    func divisionStops() async {
        await #expect(processExitsWith: .failure) {
            let machine = try? GuardedEnabledness.Machine.makeMachine()
            _ = try? machine?.successors(for: .divide)
        }
    }
}
#endif
