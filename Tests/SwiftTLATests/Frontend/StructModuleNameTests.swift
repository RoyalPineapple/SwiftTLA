import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Struct model module names")
struct StructModuleNameTests {
    @Test("The macro and source compiler both evaluate the complete initializer RHS")
    func compoundInitializer() throws {
        let machine = try NamedCounter.Machine.makeMachine(configuration: .init(start: 3))
        #expect(machine.state.count == 2)
        let model = try compiledFixture(NamedCounter.self, in: "StructModuleNameFixtures.swift")
        let parameter = try #require(model.program.layout.parameters.first)
        let entry = try #require(model.program.behavior.initializations.first)
        guard case .value(let expression) = entry.initialization else {
            Issue.record("Expected a deterministic count initializer")
            return
        }
        let bindings = CompiledBindings().binding(.integer(3), to: parameter.binder)
        let evaluator = IREvaluator(variableValues: [:], operators: model.specification.semantics.operators, bindings: bindings)
        #expect(try evaluator.evaluate(expression) == .integer(2))
    }

    @Test("The published module name and Swift declaration name belong to the same compiled model")
    func publishedModule() throws {
        let configuration = NamedCounter.Configuration(start: 6)
        let scenario = NamedCounter.Machine.ValidationScenario.run("Named", configuration: configuration, checking: [])
        let model = try compiledFixture(NamedCounter.self, in: "StructModuleNameFixtures.swift")
        let module = try model.render(validation: scenario).tlaBundle.root
        #expect(module.name == "PublishedNamedCounter")
        #expect(module.tla.contains("MODULE PublishedNamedCounter "))
        #expect(NamedCounter.Machine.ValidationScenario.modelDeclarationName == "NamedCounter")
        #expect(model.program.identity.value == scenario.compilationIdentity)

        var machine = try NamedCounter.Machine.makeMachine(configuration: configuration)
        #expect(machine.state.count == 5)
        try machine.send(.advance)
        #expect(machine.state.count == 6)
    }

    @Test("Without an explicit module name the compiler uses the Swift declaration name", arguments: ["@TLAModel", "@TLAModel(named: nil)"])
    func defaultModule(attribute: String) throws {
        let model = try CompiledModel(source: source(attribute: attribute), declarationNamed: "StandardCounter")
        #expect(try model.render().tlaBundle.root.name == "StandardCounter")
    }

    @Test("An invalid or nonliteral name is rejected before emitting either output", arguments: [
        #"named: """#,
        #"named: "bad-name""#,
        "named: customName",
        #"named: "One", named: "Two""#
    ])
    func invalidModuleName(argument: String) {
        #expect(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(source: source(attribute: "@TLAModel(\(argument))"), declarationNamed: "StandardCounter")
        }
    }

    private func source(attribute: String) -> String {
        """
        \(attribute)
        struct StandardCounter {
            var count = 0
            @TLAName("Advance") @Action mutating func advance() { count += 1 }
        }
        """
    }
}
