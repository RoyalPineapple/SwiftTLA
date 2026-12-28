import Foundation
import SwiftTLAExport
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct StateDeclarationNamesTests {

    @Test("state fields keep Swift identity when formal behavior names are occupied")
    func retainsFieldsNamedAfterBehavior() throws {
        let lexicalStems = ["WF_count": "_WF_count", "SF_count": "_SF_count", "_1": "v_1"]
        for name in ["Init", "Next", "Spec", "TRUE", "FALSE", "BOOLEAN", "STRING", "Len", "Cardinality", "Int", "Nat", "PrintT", "RandomSubset",
                     "WF_count", "SF_count", "_1"] {
            let sibling = lexicalStems[name] ?? (name == "Spec" ? "Spec__2" : "count")
            let formalName = lexicalStems[name].map { "\($0)__2" }
                ?? (["PrintT", "RandomSubset"].contains(name) ? name
                    : name == "Spec" ? "Spec__3" : "\(name)__2")
            let source = """
            @TLAModel
            struct BoundStateNames {
                private(set) var \(name) = 0
                private(set) var \(sibling) = 1

                @Action mutating func advance() { \(name) += 1 }
            }
            """
            let model = try CompiledModel(source: source, declarationNamed: "BoundStateNames")
            let program = model.program
            let api = try GeneratedMachineAPI(layout: program.layout, actions: program.behavior.actions)
            #expect(api.variables.first?.argumentLabel == name)
            // The compiler passes the formal name to the State macro (`@_TLAState(formalNames:)`), which writes the field identity.
            let file = try AuthoredSwiftSource.parse(source)
            let context = BasicMacroExpansionContext(expansionDiscriminator: "__macro_local_", sourceFiles: [
                file: .init(moduleName: "GeneratedConsumer", fullFilePath: "BoundStateNames.swift")
            ])
            let expanded = try MacroExpansionHost.expandEngineModel(file, in: context)
            #expect(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
            #expect(expanded.contains(".init(swiftName: \"\(name)\", formalName: \"\(formalName)\")"))
            let output = try checkedModel(source: source, declaration: "BoundStateNames").exported().tla
            #expect(output.contains("VARIABLES \(formalName), \(sibling)\n"))
            #expect(output.components(separatedBy: "\n").contains("    /\\ \(formalName) = 0"))
            #expect(output.contains("\(formalName)' ="))
        }
    }

    @Test("a state named vars retains its value without a conflicting generated tuple alias")
    func retainsVarsStateName() throws {
        let source = """
        @TLAModel
        struct BoundStateNames {
            private(set) var vars = 0
            private(set) var count = 1
        }
        """
        let output = try checkedModel(source: source, declaration: "BoundStateNames").exported().tla
        #expect(output.contains("VARIABLES vars, count\n"))
        #expect(!output.split(separator: "\n").contains { $0.hasPrefix("vars ==") })
        #expect(output.contains("vars2 == <<vars, count>>"))
        #expect(output.contains("[][Next]_vars2"))
    }

    @Test("escaped Swift declarations retain unescaped model identities")
    func resolvesEscapedStateNames() throws {
        let program = try compiledFixture(EscapedStateNamesModel.self, in: "StateDeclarationNamesFixtures.swift").program
        let names = Set(program.layout.variables.map(\.declaration.name))
        #expect(names.isSuperset(of: ["repeat", "default", "case"]))
        #expect(names.allSatisfy { !$0.contains("`") })
        let scenario = try #require(EscapedStateNamesModel.scenarios().first)
        #expect(EscapedStateNamesModel.Machine.formalPropertyNames[.`defer`] == "defer")
        #expect(EscapedStateNamesModel.Machine.claimSwiftNames == [.`defer`: "defer"])
        #expect(EscapedStateNamesModel.State.displayNames[\EscapedStateNamesModel.State.`repeat`] == "repeat")
        let initial = try #require(scenario.initialMachines().first)
        #expect(initial.state.`repeat` == "payload")
        #expect(initial.state.`default` == 1)
        let next = try #require(initial.successors().first?.machine)
        #expect(next.state.`repeat` == "visited")
        #expect(next.state.`default` == 2)

        let configuration = EscapedStateNamesModel.Configuration(switch: 1)
        let saved = try initial.formalProjection(of: initial.snapshot)
        let restored = try EscapedStateNamesModel.Machine._recordedInitial(saved, configuration: configuration)
        #expect(restored?.snapshot == initial.snapshot)
        let claim: EscapedStateNamesModel.Invariant = .`defer`
        #expect(initial.state.satisfies(claim, configuration: configuration))
        #expect(try next.snapshot.satisfies(claim, configuration: configuration))
        #expect(try next.satisfies(claim))
        #expect(!EscapedStateNamesModel(switch: 3).satisfies(claim))
        let outside = EscapedStateNamesModel.State(repeat: "payload", default: 3, case: false)
        #expect(!outside.satisfies(claim, configuration: configuration))
        #expect(!outside.satisfiesAll(configuration: configuration))
    }

    @Test("state labels require one nonempty literal at the declaration")
    func rejectsInvalidStateDisplayLabels() throws {
        for argument in ["1", "\"\"", "\"count \\(1)\"", "\"one\", label: \"two\""] {
            let source = """
            @TLAModel
            struct InvalidStateLabel {
                @TLAName(label: \(argument)) private(set) var count = 0
            }
            """
            do {
                _ = try CompiledModel(source: source, declarationNamed: "InvalidStateLabel")
                Issue.record("An invalid state display label compiled")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.sourceSpan.location != .unavailable)
                #expect(diagnostic.message.contains("display label") || diagnostic.message.contains("attribute"))
            }
        }
    }

    @Test("invalid state labels fail in an external Swift consumer")
    func rejectsInvalidSwiftStateLabels() throws {
        let build = try buildExternalConsumer("InvalidStateDisplayLabel")
        #expect(build.status != 0)
        let diagnostics = build.output.split(separator: "\n").filter {
            $0.contains("Use a nonempty literal display label.")
        }
        #expect(!diagnostics.isEmpty, "Expected a state-label diagnostic: \(build.output)")
        #expect(build.output.contains("InvalidStateDisplayLabel.swift:6:"))
    }

    @Test("state names and display labels derive from the Swift declarations")
    func derivesStateNames() throws {
        let program = try compiledFixture(BoundStateNamesModel.self, in: "StateDeclarationNamesFixtures.swift").program
        let names = Set(program.layout.variables.map(\.declaration.name))
        #expect(names.isSuperset(of: ["text", "Init", "seen"]))
        #expect(!names.contains("payload"))
        let displayNames = Dictionary(uniqueKeysWithValues: program.layout.variables.map { variable in
            (variable.declaration.name, variable.displayLabel ?? variable.declaration.name)
        })
        #expect(displayNames["text"] == "Current text")
        #expect(displayNames["Init"] == "Current text")
        #expect(displayNames["seen"] == "Visited?")
        #expect(BoundStateNamesModel.State.displayNames[\BoundStateNamesModel.State.text] == "Current text")
        #expect(BoundStateNamesModel.State.displayNames[\BoundStateNamesModel.State.Init] == "Current text")
        #expect(BoundStateNamesModel.State.fieldIdentities[\BoundStateNamesModel.State.Init]?.swiftName == "Init")
        #expect(BoundStateNamesModel.State.fieldIdentities[\BoundStateNamesModel.State.Init]?.formalName == "Init__2")
        let machines = try BoundStateNamesModel.Machine.initialMachines()
        #expect(machines.count == 2)
        #expect(Set(machines.map(\.state.Init)) == [0, 1])
        for machine in machines {
            #expect(machine.state.text == "payload")
            let token = try #require(TLAStateProjection.Token(validating: "Init__2"))
            #expect(try machine.formalProjection(of: machine.snapshot).value(for: token) == .int(machine.state.Init))
            let successors = try machine.successors()
            #expect(successors.count == 1)
            #expect(successors.first?.machine.state.text == "visited")
            #expect(successors.first?.machine.state.Init == machine.state.Init + 1)
        }
    }

    @Test("changing a state display label leaves formal identity unchanged")
    func stateLabelsArePresentationOnly() throws {
        func source(_ label: String) -> String {
            """
            @TLAModel
            struct LabelIdentity {
                @TLAName(label: "\(label)") private(set) var count = 0
            }
            """
        }
        let firstSource = source("Count"), secondSource = source("Number of visits")
        let first = try CompiledModel(source: firstSource, declarationNamed: "LabelIdentity").program
        let second = try CompiledModel(source: secondSource, declarationNamed: "LabelIdentity").program
        let firstExport = try checkedModel(source: firstSource, declaration: "LabelIdentity").exported()
        let secondExport = try checkedModel(source: secondSource, declaration: "LabelIdentity").exported()
        #expect(first.identity == second.identity)
        #expect(firstExport.tla == secondExport.tla)
        #expect(!secondExport.tla.contains("Number of visits"))
        #expect(first.layout.variables.map(\.declaration.name) == second.layout.variables.map(\.declaration.name))
        #expect(first.layout.variables.first?.displayLabel == "Count")
        #expect(second.layout.variables.first?.displayLabel == "Number of visits")
    }
}
