import UpstreamParity
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Struct model enabledness follows the registered action and its argument domain")
struct StructEnablednessTests {
    @Test("Each action is asked about with its arguments, and the method named next is one action")
    func enabledSteps() throws {
        let scenario = CheckRequest<EnablednessCounter>("Counter", checking: [.Available, .Progress], deadlock: nil)
        let graph = try scenario.explore(maximumStates: 4)
        #expect(graph.states.map(\.value) == [0, 2, 3])
        #expect(graph.edgeCount == 2)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.temporalResults[.Progress]?.status == .satisfied)

        var machine = try EnablednessCounter(configuredWith: .init())
        #expect(try machine.enabledActions() == [.raise(to: 2)])
        try machine.send(.raise(to: 2))
        #expect(try machine.enabledActions() == [.next])
        try machine.send(.next)
        #expect(machine.value == 3)
        #expect(try machine.enabledActions().isEmpty)

        let text = try checkedScenario(scenario, in: "StructEnablednessFixtures.swift").tlaBundle.tla
        #expect(text.contains("(ENABLED Finish) = (value = 2)"))
        #expect(text.contains("ENABLED Raise(2)"))
        #expect(text.contains("THEN ENABLED Raise(3) ELSE FALSE"))
    }

    @Test func selectedEnablednessUsesBothEndpointsOnCompletedRows() throws {
        var machine = try EnablednessCounter(configuredWith: .init())
        let claims = try machine.temporalProperties(checking: [.KeepsFinish])
        guard case .conditional(_, .always(let transition), _) = try #require(claims[.KeepsFinish]) else {
            Issue.record("Expected a conditional step predicate")
            return
        }
        let start = machine.snapshot
        try machine.send(.raise(to: 2))
        let ready = machine.snapshot
        try machine.send(.next)
        let done = machine.snapshot
        // Finish becomes enabled, then disabled. An unchanged selection
        // would skip the relation, incorrectly accepting the second move.
        #expect(try transition(start, ready))
        #expect(try !transition(ready, done))

        let scenario = CheckRequest<EnablednessCounter>("Finish", checking: [.KeepsFinish], deadlock: nil)
        let graph = try scenario.explore(maximumStates: 4)
        #expect(graph.states.map(\.value) == [0, 2, 3])
        #expect(graph.edgeCount == 2)
        #expect(graph.temporalResults[.KeepsFinish]?.status == .violated)
    }

    @Test("An inferred enum payload selects its declared case and formal action")
    func enumArgument() throws {
        var machine = try EnablednessSignal(configuredWith: .init())
        #expect(try machine.enabledActions() == [.receive(from: .ready)])
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        try machine.send(.receive(from: .ready))
        #expect(try machine.enabledActions().isEmpty)
        #expect(try machine.violatedInvariants(atLevel: 2).isEmpty)
    }

    @Test("A source-only compilation rejects foreign, unknown or mismatched generated cases")
    func invalidCases() throws {
        for (selection, expected) in [
            (".action(Foreign.Action.step)", "generated Action case"),
            (".action(.missing)", "generated Action case"),
            (".action(.step)", "declared arguments and labels"),
            (".action(.step(wrong: 1))", "declared arguments and labels"),
            (".action(.pair(a: true, b: false))", "at most one parameter"),
            (".other", ".action with a case"),
            (".next", ".action with a case")
        ] {
            let source = """
            @TLAModel struct Bad {
                private(set) var value = 0
                @TLAName("Step") @Action mutating func step(@In(1...2) to target: Int) { value = target }
                @TLAName("Pair") @Action mutating func pair(a: Bool, b: Bool) { value = 1 }
                @TLAName("Legal") @Invariant var legal: Bool { isEnabled(\(selection)) }
            }
            """
            do {
                _ = try CompiledModel(source: source, declarationNamed: "Bad")
                Issue.record("Accepted \(selection)")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains(expected), "\(diagnostic)")
            }
        }
    }
}
