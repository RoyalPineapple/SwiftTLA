import CompilerFixtures
import SwiftTLACompiler
import Testing

struct NestedModuleBindingTests {
    @Test func innerAndOuterCountKeepTheirOwnInitializersAndWrites() throws {
        let model = try CompiledModel(fixtureSource: """
            enum Outer {
                struct State { var count = 10 }
                struct Configuration { @TLADomain(IntRange(1, through: 2)) let increment: Int }
                enum Action: String, CaseIterable { case advance }
                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
                        let inner = TLASpec("Inner") {
                            let count = Var<Int>("count")
                            Variable(count, 2)
                            SwiftTLA.Action("advance") { count.becomes(count + 1) }
                        }
                        Do(Action.advance) { state.count.set(state.count + config.increment) }
                        let target = Instance("Target", of: inner)
                        target
                        let matches = Refinement(instance: target, mappings: [
                            .init(Var<Int>("count"), from: state.count - 8)
                        ])
                        matches
                        let single = Validation(label: "Single") { Bind(config.increment, to: 1) }
                        single
                    }
                }
            }
            """, declarationNamed: "Outer")
        let bundle = try model.render(validation: "single").tlaBundle
        try #require(bundle.imports.count == 1)
        let inner = try #require(bundle.imports.first)
        #expect(bundle.root.tla.contains("count = 10"))
        #expect(bundle.root.tla.contains("count + increment"))
        #expect(inner.tla.contains("count = 2"))
        #expect(inner.tla.contains("count + 1"))
        #expect(!inner.tla.contains("increment"))
    }
}
