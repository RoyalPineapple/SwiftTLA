import UpstreamParity
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Struct model module names")
struct StructModuleNameTests {
    @Test("The generated machine evaluates the complete initializer RHS")
    func compoundInitializer() throws {
        let machine = try NamedCounter(configuredWith: .init(start: 3))
        #expect(machine.count == 2)
    }

    @Test("The published module name and Swift declaration name belong to the same compiled model")
    func publishedModule() throws {
        let configuration = NamedCounter.Configuration(start: 6)
        let scenario = CheckRequest<NamedCounter>("Named", configuration: configuration, checking: [])
        let module = try checkedScenario(scenario, in: "StructModuleNameFixtures.swift").tlaBundle.root
        #expect(module.name == "PublishedNamedCounter")
        #expect(module.tla.contains("MODULE PublishedNamedCounter "))
        #expect(CheckRequest<NamedCounter>.modelDeclarationName == "NamedCounter")

        var machine = try NamedCounter(configuredWith: configuration)
        #expect(machine.count == 5)
        try machine.send(.advance)
        #expect(machine.count == 6)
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
