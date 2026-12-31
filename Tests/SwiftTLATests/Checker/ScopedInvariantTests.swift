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
        let complete = try checkedScenario(scenarios[0], in: "ScopedInvariantFixtures.swift")
        let rendered = try checkedScenario(scenarios[1], in: "ScopedInvariantFixtures.swift")
        let all = try NativeScenarioRun(scenarios[0], rendered: complete, maximumStates: 4)
        let selected = try NativeScenarioRun(scenarios[1], rendered: rendered, maximumStates: 4)
        try all.validateExpectations()
        try selected.validateExpectations()
        let exhaustive = try NativeModelRun(scenarios[0].explore(maximumStates: 4), rendered: complete)
        #expect(exhaustive.graph == selected.native.graph)
        #expect(exhaustive.graph.graph.states.count == 4)
        #expect(all.native.graph == nil)
        #expect(all.native.checks.properties["stable"] == .unavailable)
        #expect(scenarios[0].checking.properties == [.stable, .unvisited, .top])
        #expect(scenarios[1].checking.properties == [.stable, .top])
        let cfg = try #require(rendered.tlaBundle.root.cfg)
        #expect(cfg.contains("INVARIANT stable"))
        #expect(cfg.contains("INVARIANT top"))
        #expect(!cfg.contains("INVARIANT unvisited"))
        let first = try CheckedTurn(model: ScopedInvariantMachine.self, in: "ScopedInvariantFixtures.swift")
        let repeated = try CheckedTurn(model: ScopedInvariantMachine.self, in: "ScopedInvariantFixtures.swift")
        #expect(first.checked == repeated.checked)
        #expect(first.bundle.tla == repeated.bundle.tla)
    }
}
