import CompilerFixtures
import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ScopedInvariantTests {
    @Test("outer scenarios select inner predicates without changing the complete graph")
    func preservesScopesAndIdentity() throws {
        let scenarios = try ScopedInvariantMachine.scenarios()
        let all = try NativeScenarioRun(scenarios[0], rendered: compiledFixture(ScopedInvariantMachine.self, in: "ScopedInvariantFixtures.swift").render(validation: scenarios[0]), maximumStates: 4)
        let selected = try NativeScenarioRun(scenarios[1], rendered: compiledFixture(ScopedInvariantMachine.self, in: "ScopedInvariantFixtures.swift").render(validation: scenarios[1]), maximumStates: 4)
        try all.validateExpectations()
        try selected.validateExpectations()
        let exhaustive = try NativeModelRun(scenarios[0].explore(maximumStates: 4), rendered: compiledFixture(ScopedInvariantMachine.self, in: "ScopedInvariantFixtures.swift").render(validation: scenarios[0]))
        #expect(exhaustive.graph == selected.native.graph)
        #expect(exhaustive.graph.graph.states.count == 4)
        #expect(all.native.graph == nil)
        #expect(all.native.checks.properties["stable"] == .unavailable)
        #expect(scenarios[0].checking.properties == [.stable, .unvisited, .top])
        #expect(scenarios[1].checking.properties == [.stable, .top])
        let rendered = try compiledFixture(ScopedInvariantMachine.self, in: "ScopedInvariantFixtures.swift").render(validation: scenarios[1])
        let cfg = try #require(rendered.tlaBundle.root.cfg)
        #expect(cfg.contains("INVARIANT stable"))
        #expect(cfg.contains("INVARIANT top"))
        #expect(!cfg.contains("INVARIANT unvisited"))
        #expect(try syntaxSpecification(ScopedInvariantMachine.self, in: "ScopedInvariantFixtures.swift").identity == syntaxSpecification(ScopedInvariantMachine.self, in: "ScopedInvariantFixtures.swift").identity)
    }
}
