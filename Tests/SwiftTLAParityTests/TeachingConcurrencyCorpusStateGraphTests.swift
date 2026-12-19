import PortTestScope
import PortRegistry
import UpstreamPorts
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct TeachingConcurrencyCorpusStateGraphTests {
    @Test("The five-process Simple configuration checks its complete graph and three invariants")
    func configuredSimple() throws {
        let scenario = TeachingSimpleChecks.published.request
        #expect(scenario.name == "simpleValidation")
        #expect(scenario.displayName == "Simple")
        let start = try #require(try scenario.initialMachines().first)
        #expect(try start.fairnessConditions().isEmpty)
        let ids = 0..<5
        #expect(start.state.flags == Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) }))
        #expect(start.state.observations == Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) }))
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        let projected = try start.formalProjection(of: start.snapshot)
        let positions = Dictionary(uniqueKeysWithValues: ids.map { (TLAValue.int($0), TLAValue.string("a")) })
        #expect(projected.value(for: pc) == .function(positions))
        let run = try NativeScenarioRun(scenario, maximumStates: 1_000)
        let module = run.native.rendered.tlaBundle.root.tla
        #expect(!module.contains("WF_") && !module.contains("SF_"))
        try run.validateExpectations()
        #expect(run.coverage.coversCompleteScenario)
        let graph = try #require(run.native.graph).graph
        #expect(graph.initialStateKeys.count == 1)
        #expect(graph.states.count == 723)
        #expect(graph.observedActions.contains("Terminating"))
        #expect(run.native.checks.properties == [
            "PCorrect": .satisfied, "TypeOK": .satisfied, "Inv": .satisfied
        ])
        #expect(run.native.checks.deadlock == .satisfied)
    }

    @Test("The eight-process SimpleRegular configuration checks its complete graph and three invariants")
    func configuredSimpleRegular() throws {
        let scenario = TeachingSimpleRegularChecks.published.request
        #expect(scenario.name == "simpleRegularValidation")
        #expect(scenario.displayName == "SimpleRegular")
        let start = try #require(try scenario.initialMachines().first)
        #expect(try start.fairnessConditions().isEmpty)
        let ids = 0..<8
        #expect(start.state.flags == Dictionary(uniqueKeysWithValues: ids.map { ($0, Set([0])) }))
        #expect(start.state.observations == Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) }))
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        let projected = try start.formalProjection(of: start.snapshot)
        let positions = Dictionary(uniqueKeysWithValues: ids.map { (TLAValue.int($0), TLAValue.string("a1")) })
        #expect(projected.value(for: pc) == .function(positions))
        let run = try NativeScenarioRun(scenario, maximumStates: 300_000)
        let module = run.native.rendered.tlaBundle.root.tla
        #expect(!module.contains("WF_") && !module.contains("SF_"))
        try run.validateExpectations()
        #expect(run.coverage.coversCompleteScenario)
        let graph = try #require(run.native.graph).graph
        #expect(graph.initialStateKeys.count == 1)
        #expect(graph.states.count == 277_726)
        #expect(graph.edgeCount == 1_454_775)
        #expect(graph.observedActions.contains("Terminating"))
        #expect(run.native.checks.properties == [
            "PCorrect": .satisfied, "TypeOK": .satisfied, "Inv": .satisfied
        ])
        #expect(run.native.checks.deadlock == .satisfied)
    }

    @Test("SimpleRegular keeps both reads during a write and terminates only after both processes finish")
    func interleavedRead() throws {
        let machine = try TeachingSimpleRegularModel.Machine.makeMachine(configuration: .init(processCount: 2))
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        var writing = machine
        let readFirst = TeachingSimpleRegularModel.Action.readPredecessor(process: 0)
        try writing.step(.beginWrite(process: 0))
        try writing.step(.finishWrite(process: 0))
        try writing.step(.beginWrite(process: 1))
        let beforeRead = writing.snapshot
        #expect(throws: GeneratedMachineError.ambiguousAction) { try writing.step(readFirst) }
        #expect(writing.snapshot == beforeRead)
        let alternatives = try writing.successors(for: readFirst)
        #expect(alternatives.count == 2)
        #expect(Set(alternatives.compactMap { $0.state.observations[0] }) == [0, 1])
        for var outcome in alternatives {
            let intermediate = try outcome.formalProjection(of: outcome.snapshot)
            #expect(intermediate.value(for: pc) == .function([.int(0): .string("Done"), .int(1): .string("a2")]))
            #expect(try outcome.enabledActions() == [.finishWrite(process: 1)])
            try outcome.step(.finishWrite(process: 1))
            try outcome.step(.readPredecessor(process: 1))
            #expect(outcome.state.observations[1] == 1)
            let completed = outcome.snapshot
            let projection = try outcome.formalProjection(of: completed)
            #expect(projection.value(for: pc) == .function([.int(0): .string("Done"), .int(1): .string("Done")]))
            let enabled = try outcome.enabledActions()
            #expect(enabled.count == 1)
            let terminal = try #require(enabled.first)
            #expect(try outcome.formalCall(for: terminal).name == "Terminating")
            try outcome.step(terminal)
            #expect(outcome.snapshot == completed)
        }
    }
}
