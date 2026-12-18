import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Struct model enabledness follows the registered action and its argument domain")
struct StructEnablednessTests {
    @Test("Each action is asked about with its arguments, and the method named next is one action")
    func enabledSteps() throws {
        let scenario = EnablednessCounter.Machine.ValidationScenario.run("Counter", checking: [.Available, .Progress], deadlock: nil)
        let graph = try scenario.explore(maximumStates: 4)
        #expect(graph.states.map(\.state.value) == [0, 2, 3])
        #expect(graph.edgeCount == 2)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.temporalResults[.Progress]?.status == .satisfied)

        var machine = try EnablednessCounter.Machine.makeMachine()
        #expect(try machine.enabledActions() == [.raise(to: 2)])
        try machine.send(.raise(to: 2))
        #expect(try machine.enabledActions() == [.next])
        try machine.send(.next)
        #expect(machine.state.value == 3)
        #expect(try machine.enabledActions().isEmpty)

        let model = try compiledFixture(EnablednessCounter.self, in: "StructEnablednessFixtures.swift")
        let text = try model.render(validation: scenario).tlaBundle.tla
        #expect(text.contains("(ENABLED Finish) = (value = 2)"))
        #expect(text.contains("ENABLED Raise(2)"))
        #expect(text.contains("THEN ENABLED Raise(3) ELSE FALSE"))
    }

    @Test("An inferred enum payload selects its declared case and formal action")
    func enumArgument() throws {
        var machine = try EnablednessSignal.Machine.makeMachine()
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
                var value = 0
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
