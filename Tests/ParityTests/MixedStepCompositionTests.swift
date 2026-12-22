import PortTestScope
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct MixedStepCompositionTests {
    @Test("independent and algorithm steps share generated state without sharing control")
    func composesIndependentAndAlgorithmSteps() throws {
        let scenario = try #require(MixedStepComposition.scenarios().first)
        let initial = try #require(scenario.initialMachines().first)
        let advance = MixedStepComposition.Machine.Action.advance(process: .only)
        #expect(try initial.enabledActions() == [advance])
        let advanced = try #require(try initial.successors(for: advance).first)
        #expect(advanced.state.value == 1)
        let reset = try #require(try advanced.successors(for: .reset).first)
        #expect(reset.state.value == 0)
        #expect(reset.snapshot != initial.snapshot)
        let position = try #require(TLAStateProjection.Token(validating: "pc"))
        let advancedSlot = try #require(TLAStateProjection.Token(validating: "advanced"))
        let initialProjection = try initial.formalProjection(of: initial.snapshot)
        let resetProjection = try reset.formalProjection(of: reset.snapshot)
        #expect(initialProjection.value(for: advancedSlot) == .function([.string("only"): .bool(false)]))
        #expect(resetProjection.value(for: advancedSlot) == .function([.string("only"): .bool(true)]))
        #expect(resetProjection.value(for: position) == .function([.string("only"): .string("advance")]))
        #expect(initialProjection.value(for: position) == resetProjection.value(for: position))
        let completed = try #require(try advanced.successors(for: advance).first)
        #expect(completed.state.value == 2)
        #expect(try reset.successors(for: advance).first?.snapshot == completed.snapshot)
        #expect(try completed.enabledActions().isEmpty)

        let graph = try scenario.explore(maximumStates: 10)
        #expect(graph.transitions.count == 4)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 4)
        #expect(graph.deadlockedStates == [completed.snapshot])
        let rendered = try renderCorpusValidation(scenario)
        let projection = try #require(rendered.positionProjection?.processes.first)
        #expect(try projection.position("advance") == "advance")
        #expect(throws: EvidenceFormatError.self) { try projection.position("reset") }
        #expect(rendered.tlaBundle.root.name == "MixedStepComposition")
        #expect(Set(rendered.actions.map(\.sourceName)).isSuperset(of: ["advance", "reset"]))
        let run = try NativeScenarioRun(scenario, maximumStates: 10)
        try run.validateExpectations()
    }
}
