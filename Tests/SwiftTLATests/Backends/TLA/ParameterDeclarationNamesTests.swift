import SwiftTLAExport
import UpstreamParity
import SwiftTLACompilerSupport
@testable import SwiftTLA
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
        var machine = try UpstreamDeclarationNames.Machine.makeMachine(configuration: configuration)
        #expect(machine.configuration.writers == [1, 2])
        #expect(machine.state.published == -1)
        try machine.send(.publish)
        #expect(machine.state.published == 0)
        #expect(machine.state.nextSequence == 1)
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
        let program = try compiledFixture(UpstreamDeclarationNames.self, in: "ParameterDeclarationNamesFixtures.swift").program
        #expect(program.layout.variables.map(\.formalName) == ["published", "next_sequence"])
        let parameter = try #require(program.layout.parameters.first)
        #expect(program.binderNames[parameter.binder] == "Writers")
    }

    @Test("an exact request identifies its Swift declaration when allocation cannot honor it",
          arguments: ["published", "Writers", "IF", "Init", "vars", "Bad-Name", ""])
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

    @Test("a configured parameter and a model value can share their published spelling")
    func modelValueCollision() throws {
        let scenarios = try ParameterAndModelValueNames.scenarios()
        try #require(scenarios.count == 2)
        for scenario in scenarios {
            let selected = scenario.configuration.leader
            let machine = try #require(scenario.initialMachines().first)
            #expect(machine.state.fixed == .leader)
            #expect(machine.state.selected == selected)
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
        let program = try compiledFixture(LabeledParametersModel.self, in: "ParameterDeclarationNamesFixtures.swift").program
        let parameters = program.layout.parameters.map(\.reference)
        #expect(parameters.map(\.name) == ["limit", "enabled"])
        #expect(parameters.map { $0.displayLabel ?? $0.name } == ["Visit limit", "enabled"])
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
        func compile(_ label: String) throws -> IRProgram {
            try CompiledModel(fixtureSource: """
            @TLAModel
            struct ParameterIdentity {
                @TLAName(label: "\(label)") @In(0...2) let \(name): Int
            private(set) var visits = 0
            }
            """, declarationNamed: "ParameterIdentity").program
        }
        let first = try compile("Visit limit")
        let second = try compile("Maximum visits")
        #expect(first.identity == second.identity)
        #expect(first.layout.parameters.first?.reference.name == name)
        #expect(first.layout.parameters.first?.reference.name == second.layout.parameters.first?.reference.name)
        #expect(first.layout.parameters.first?.reference.displayLabel == "Visit limit")
        #expect(second.layout.parameters.first?.reference.displayLabel == "Maximum visits")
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
        let program = try CompiledModel(fixtureSource: source, declarationNamed: "KeywordParameter").program
        let parameter = try #require(program.layout.parameters.first)
        #expect(parameter.reference.name == name)
        let physical = try #require(program.binderNames[parameter.binder])
        #expect(physical != name && isTLADeclarationName(physical))

        let module = try checkedModel(source: source, declaration: "KeywordParameter").exported().tla
        let lines = module.split(separator: "\n")
        #expect(lines.contains("CONSTANT \(physical)"))
        #expect(lines.contains("holds == \(physical)"))
        #expect(lines.contains("ASSUME holds"))
        #expect(!lines.contains("ASSUME \(name)"))
    }

    @Test("equal parameter labels preserve distinct declarations")
    func duplicateParameterLabelsRemainDistinct() throws {
        let parameters = try CompiledModel(fixtureSource: """
        @TLAModel
        struct ParameterLabels {
            @TLAName(label: "Shared label") let first: Bool
            @TLAName(label: "Shared label") let second: Bool
            private(set) var visits = 0
        }
        """, declarationNamed: "ParameterLabels").program.layout.parameters.map(\.reference)
        #expect(parameters.map(\.name) == ["first", "second"])
        #expect(parameters.map(\.displayLabel) == ["Shared label", "Shared label"])
    }

    @Test("invalid parameter labels fail in an external Swift consumer")
    func rejectsInvalidSwiftParameterLabel() throws {
        let build = try buildExternalConsumer("InvalidParameterDisplayLabel")
        #expect(build.status != 0)
        let diagnostics = build.output.split(separator: "\n").filter {
            $0.contains("Use a nonempty literal display label.")
        }
        #expect(!diagnostics.isEmpty, "Expected a parameter-label diagnostic: \(build.output)")
        #expect(build.output.contains("InvalidParameterDisplayLabel.swift:6:"))
    }
}
