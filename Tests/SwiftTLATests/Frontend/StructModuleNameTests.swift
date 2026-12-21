import UpstreamParity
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
        let scenario = CheckRequest<NamedCounter.Machine>("Named", configuration: configuration, checking: [])
        let model = try compiledFixture(NamedCounter.self, in: "StructModuleNameFixtures.swift")
        let module = try checkedScenario(scenario, in: "StructModuleNameFixtures.swift").tlaBundle.root
        #expect(module.name == "PublishedNamedCounter")
        #expect(module.tla.contains("MODULE PublishedNamedCounter "))
        #expect(CheckRequest<NamedCounter.Machine>.modelDeclarationName == "NamedCounter")
        #expect(model.program.identity.value == scenario.compilationIdentity)

        var machine = try NamedCounter.Machine.makeMachine(configuration: configuration)
        #expect(machine.state.count == 5)
        try machine.send(.advance)
        #expect(machine.state.count == 6)
    }

    @Test("Without @TLAName the compiler uses the Swift declaration name")
    func defaultModule() throws {
        let model = try CheckedTurn(source: source(attribute: "@TLAModel"), declaration: "StandardCounter")
        #expect(model.bundle.root.name == "StandardCounter")
    }

    @Test("@TLAName on the model struct names the module")
    func renamedModule() throws {
        let source = source(attribute: #"@TLAName("Published") @TLAModel"#)
        let model = try CheckedTurn(source: source, declaration: "StandardCounter")
        let module = model.bundle.root
        #expect(module.name == "Published")
        #expect(module.tla.contains("MODULE Published "))
    }

    @Test("An invalid or nonliteral module name is rejected before emitting either output", arguments: [
        #"@TLAName("")"#,
        #"@TLAName("bad-name")"#,
        "@TLAName(customName)",
        #"@TLAName("One") @TLAName("Two")"#,
        #"@TLAName(label: "Counter")"#
    ])
    func invalidModuleName(attribute: String) throws {
        let error = try #require(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(source: source(attribute: attribute + " @TLAModel"), declarationNamed: "StandardCounter")
        }
        #expect(error.message.contains("Give the model one TLA+ module name with one `@TLAName(\"Name\")`"))
    }

    @Test("The old module name argument is rejected with the new spelling")
    func oldModuleNameArgument() throws {
        let error = try #require(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(source: source(attribute: #"@TLAModel(named: "Published")"#), declarationNamed: "StandardCounter")
        }
        #expect(error.message.contains("Write `@TLAName(\"Name\") @TLAModel` to give the module another TLA+ name."))
    }

    private func source(attribute: String) -> String {
        """
        \(attribute)
        struct StandardCounter {
            private(set) var count = 0
            @TLAName("Advance") @Action mutating func advance() { count += 1 }
        }
        """
    }
}
