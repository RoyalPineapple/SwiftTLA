import SwiftTLAExport
import UpstreamParity
import SwiftTLACompilerSupport
@testable import SwiftTLA
import enum SwiftTLAGateCore.GateRule
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

@Suite struct ParameterDeclarationNamesTests {
    @Test("a TLA+ name is letters, digits and underscores with a letter somewhere, so it may start with a digit")
    func digitLeadingNames() {
        #expect(isTLADeclarationName("2avSent"))
        #expect(isTLADeclarationName("1b"))
        #expect(!isTLADeclarationName("2"))
        #expect(!isTLADeclarationName("2-av"))
        #expect(!isTLADeclarationName("IN"))
    }

    @Test("exact upstream names survive configuration, execution and formal export")
    func exactNamesAcrossGeneratedMachine() throws {
        let configuration = UpstreamDeclarationNames.Configuration(writers: [1, 2])
        let scenario = try #require(UpstreamDeclarationNames.scenarios().first)
        #expect(scenario.configuration == configuration)
        var machine = try UpstreamDeclarationNames(configuredWith: configuration)
        #expect(machine.configuration.writers == [1, 2])
        #expect(machine.published == -1)
        try machine.send(.publish)
        #expect(machine.published == 0)
        #expect(machine.nextSequence == 1)
        let projection = try machine.formalProjection(of: machine.snapshot)
        let sequence = try #require(TLAStateProjection.Token(validating: "next_sequence"))
        #expect(projection.value(for: sequence) == .int(1))
        let graph = try scenario.explore(maximumStates: 4)
        let violation = try #require(graph.safetyViolations.first { $0.value.contains(.invariant(.Unpublished)) })
        let trace = try graph.trace(to: violation.key)
        #expect(trace.compactMap(\.action) == [.publish])
        #expect(try trace.map { try machine.formalProjection(of: $0.state).value(for: sequence) } == [.int(0), .int(1)])
        let generated = try checkedScenario(scenario, in: "ParameterDeclarationNamesFixtures.swift").tlaBundle
        #expect(generated.tla.contains("CONSTANT Writers"))
        #expect(generated.tla.contains("next_sequence'"))
        #expect(generated.cfg.contains("CONSTANT Writers = {1, 2}"))
        let checked = try CheckedTurn(model: UpstreamDeclarationNames.self, in: "ParameterDeclarationNamesFixtures.swift").checked
        #expect(checked.fields.map { $0.name.tla ?? $0.name.swift } == ["published", "next_sequence"])
        #expect(checked.settings.map { $0.name.tla ?? $0.name.swift } == ["Writers"])
    }

    @Test("an exact request identifies its Swift declaration when allocation cannot honor it",
          arguments: ["published", "Writers", "IF", "Init", "vars", "Bad-Name"])
    func rejectsUnavailableExactNames(_ requested: String) throws {
        let source = """
        @TLAModel
        struct UnavailableName {
            @TLAName("Writers") let writers: Bool
            private(set) var published = -1
            @TLAName("\(requested)") private(set) var nextSequence = 0

            @Action mutating func stay() throws {
                try #when(true)
            }
        }
        """
        do {
            _ = try CompiledModel(fixtureSource: source, declarationNamed: "UnavailableName")
            Issue.record("Accepted unavailable name '\(requested)'")
        } catch let error as CompilationDiagnostic {
            #expect(error.code == .invalidFormalDeclaration)
            #expect(error.description.contains("nextSequence"))
            #expect(error.description.contains("'\(requested)'"))
        }
    }

    @Test("an empty @TLAName is refused at the mark")
    func rejectsEmptyExactName() throws {
        let source = """
        @TLAModel
        struct UnavailableName {
            @TLAName("") private(set) var nextSequence = 0
            @Action mutating func stay() throws { try #when(true) }
        }
        """
        #expect(try gateRefusals(in: source) == [GateRefusal(.formalNameShape, line: 3)])
    }

    @Test("a configured parameter and a model value can share their published spelling")
    func modelValueCollision() throws {
        let scenarios = try ParameterAndModelValueNames.scenarios()
        try #require(scenarios.count == 2)
        for scenario in scenarios {
            let selected = scenario.configuration.leader
            let machine = try #require(scenario.initialMachines().first)
            #expect(machine.fixed == .leader)
            #expect(machine.selected == selected)
            let output = try checkedScenario(scenario, in: "ParameterDeclarationNamesFixtures.swift").tlaBundle
            #expect(output.cfg.split(separator: "\n").filter { $0.hasPrefix("CONSTANT Leader = ") } ==
                ["CONSTANT Leader = \(selected == .leader ? "Leader" : "Other")"])
            let assignments = output.cfg.split(separator: "\n")
            let valueBinding = try #require(assignments.first {
                $0.hasPrefix("CONSTANT ") && !$0.hasPrefix("CONSTANT Leader = ") && $0.hasSuffix(" = Leader")
            })
            let valueSymbol = valueBinding.dropFirst("CONSTANT ".count).dropLast(" = Leader".count)
            let domain = try #require(output.tla.split(separator: "\n").first { $0.hasPrefix("ASSUME Leader \\in") })
            #expect(domain.contains("{\(valueSymbol), Other}"))
            #expect(!domain.contains("{Leader, Other}"))
            #expect(output.tla.contains("fixed = \(valueSymbol)"))
            #expect(output.tla.contains("selected = Leader"))
        }
    }

    @Test("parameter labels appear in typed configuration and compilation reports")
    func exposesParameterDisplayNames() throws {
        let checked = try CheckedTurn(model: LabeledParametersModel.self, in: "ParameterDeclarationNamesFixtures.swift").checked
        #expect(checked.settings.map(\.name.swift) == ["limit", "enabled"])
        #expect(LabeledParametersModel.Configuration.displayNames[\LabeledParametersModel.Configuration.limit] == "Visit limit")
        #expect(LabeledParametersModel.Configuration.displayNames[\LabeledParametersModel.Configuration.enabled] == "enabled")

        let scenario = try #require(LabeledParametersModel.scenarios().first)
        let machine = try #require(scenario.initialMachines().first)
        #expect(machine.configuration.limit == 1)
        #expect(try !checkedScenario(scenario, in: "ParameterDeclarationNamesFixtures.swift").tlaBundle.tla.contains("Visit limit"))
    }

    @Test("changing a parameter label preserves compiled identity",
        arguments: ["limit", "IF", "LET", "CONSTANTS", "TRUE", "FALSE", "BOOLEAN", "STRING"])
    func labelIsPresentationOnly(name: String) throws {
        func source(_ label: String) -> String {
            """
            @TLAModel
            struct ParameterIdentity {
                @TLAName(label: "\(label)") @In(0...2) let \(name): Int
            private(set) var visits = 0
            }
            """
        }
        func compile(_ label: String) throws -> (generated: String, setting: String?) {
            let generated = try CompiledModel(fixtureSource: source(label), declarationNamed: "ParameterIdentity")
                .nativeMembers().map(\.description).joined(separator: "\n")
            let checked = try checkedModel(source: source(label), declaration: "ParameterIdentity")
            return (generated, checked.settings.first?.name.swift)
        }
        let first = try compile("Visit limit")
        let second = try compile("Maximum visits")
        #expect(try generatedIdentity(in: first.generated) == generatedIdentity(in: second.generated))
        #expect(first.setting == name)
        #expect(second.setting == name)
        // The label is presentation: the `Configuration` macro writes it from the source, not the model's members.
        #expect(!first.generated.contains("Visit limit"))
        #expect(!second.generated.contains("Maximum visits"))
    }

    @Test("An accepted keyword parameter uses its legal constant in declarations and reads",
          arguments: ["IF", "LET", "CONSTANTS", "TRUE", "BOOLEAN", "STRING"])
    func keywordParametersRetainSourceAndFormalNames(name: String) throws {
        let source = """
        @TLAModel
        struct KeywordParameter {
            let \(name): Bool
            @Assumption var holds: Bool { \(name) }
        }
        """
        let checked = try checkedModel(source: source, declaration: "KeywordParameter")
        #expect(checked.settings.map(\.name.swift) == [name])
        let module = try checked.exported().tla
        let lines = module.split(separator: "\n")
        let constants = lines.filter { $0.hasPrefix("CONSTANT ") }
        try #require(constants.count == 1, "\(module)")
        let physical = String(constants[0].dropFirst("CONSTANT ".count))
        #expect(physical != name && isTLADeclarationName(physical))
        #expect(lines.contains("CONSTANT \(physical)"))
        #expect(lines.contains("holds == \(physical)"))
        #expect(lines.contains("ASSUME holds"))
        #expect(!lines.contains("ASSUME \(name)"))
    }

    @Test("equal parameter labels preserve distinct declarations")
    func duplicateParameterLabelsRemainDistinct() throws {
        let source = """
        @TLAModel
        struct ParameterLabels {
            @TLAName(label: "Shared label") let first: Bool
            @TLAName(label: "Shared label") let second: Bool
            private(set) var visits = 0
        }
        """
        _ = try CompiledModel(fixtureSource: source, declarationNamed: "ParameterLabels").nativeMembers()
        let checked = try checkedModel(source: source, declaration: "ParameterLabels")
        #expect(checked.settings.map(\.name.swift) == ["first", "second"])
        #expect(try checked.exported().tla.contains("CONSTANTS first, second"))
    }
}
