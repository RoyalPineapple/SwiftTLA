import Foundation
import SwiftParser
import SwiftParserDiagnostics
import SwiftBasicFormat
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLA
import SwiftTLAGateCore
import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

/// 0 when the check stops at `property` once it has taken `actions`, and otherwise a code that names what it found.
private func counterexampleStatus<Machine: StateMachine>(
    _ machines: () throws -> [Machine], violating property: Machine.Property, after actions: [Machine.Action?]
) -> Int32 {
    guard let initial = try? machines(),
          let result = try? ReachabilityGraph.check(initialMachines: initial, maximumStates: 16) else { return 2 }
    guard case .counterexample(let found) = result else { return 3 }
    guard found.violations == [.invariant(property)] else { return 4 }
    return found.trace.map { $0.action } == actions ? 0 : 5
}

@Suite("An assertion in a step is checked at the state its turn starts from")
struct StepAssertionTests {
    /// The checked declaration of each fixture model, read from the fixture file.
    private func checked(_ name: String) throws -> Gate.DeclarationResult {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("StepAssertionFixtures.swift")
        let file = Parser.parse(source: try String(contentsOf: url, encoding: .utf8))
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first { $0.name.text == name })
        let result = Gate.check(declaration: model)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics.map(\.message))")
        return result
    }

    @Test("Gate finds each assertion a turn reaches, the arms a choice selects and the steps that assert", arguments: [
        ("QualifiedAssertionModel", 1, 0, ["_swiftTLAAsserting_write"]),
        ("SelfHelperAssertionModel", 1, 0, ["_swiftTLAAsserting_write", "_swiftTLAAsserting_check"])
    ] as [(String, Int, Int, [String])])
    func sites(model: String, assertions: Int, arms: Int, copies: [String]) throws {
        let result = try checked(model)
        let plan = try #require(result.processes.first?.plan)
        #expect(plan.assertionSites.count == assertions)
        #expect(plan.turns.flatMap(\.choiceArms).count == arms)
        #expect(result.assertionMethods.map(\.name.text) == copies)
    }

    #if os(macOS) || os(Linux)
    @Test("`Swift.assert` is the same primitive as `assert`")
    func qualifiedAssert() async {
        await #expect(processExitsWith: .success) {
            exit(counterexampleStatus({ try QualifiedAssertionModel.Machine.initialMachines() },
                violating: .__pcal_assert_0, after: [nil]))
        }
    }

    @Test("An assertion reached through `self.helper()` is checked")
    func selfHelperAssert() async {
        await #expect(processExitsWith: .success) {
            exit(counterexampleStatus({ try SelfHelperAssertionModel.Machine.initialMachines() },
                violating: .__pcal_assert_0, after: [nil]))
        }
    }

    #endif

    private static let switched = """
        @TLAModel struct SwitchedAssertion {
            private(set) var value = 0

            @Process private static func run() async throws {
                try await pick()
            }

            @Step private mutating func pick() throws {
                let picked = try #oneOf([1, 2])
                value = picked
                switch picked {
                case 1: assert(value == 1)
                default: assert(value == 1)
                }
            }
        }
        """

    @Test("A switch on a chosen value has an assertion and an arm for each case")
    func switchedSites() throws {
        let model = try #require(Parser.parse(source: Self.switched).statements.first?.item.as(StructDeclSyntax.self))
        let result = Gate.check(declaration: model)
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics.map(\.message))")
        let plan = try #require(result.processes.first?.plan)
        #expect(plan.assertionSites.count == 2)
        #expect(plan.turns.flatMap(\.choiceArms).count == 2)
    }

    @Test("The machine for a switch on a chosen value with an assertion in each arm is valid Swift")
    func switchedMachineParses() throws {
        let members = try CompiledModel(source: Self.switched, declarationNamed: "SwitchedAssertion").nativeMembers()
        // The machine's members belong in the model's type, where `static` is allowed. The macro host formats them.
        let generated = Parser.parse(source: "extension SwitchedAssertion {\n" + members.map { $0.formatted().description }.joined(separator: "\n") + "\n}")
        let diagnostics = ParseDiagnosticsGenerator.diagnostics(for: generated)
        #expect(diagnostics.isEmpty, "\(diagnostics.prefix(3).map { "\($0.message) at \($0.node.trimmedDescription.prefix(160))" })")
    }

    @Test("A statement helper that calls itself is refused at the call")
    func recursiveHelperRefused() throws {
        let file = Parser.parse(source: """
            @TLAModel struct RecursiveAssertion {
                private(set) var value = 0

                @Process private static func run() async throws {
                    try await write()
                }

                @Step private mutating func write() {
                    value = 1
                    check(depth: 2)
                }

                private func check(depth: Int) {
                    if depth > 0 {
                        check(depth: depth - 1)
                    } else {
                        assert(value == 2)
                    }
                }
            }
            """)
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let mark = try #require(model.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        _ = try MacroExpansionHost.ModelMacro.expansion(of: mark, providingMembersOf: model, conformingTo: [], in: context)
        let messages = context.diagnostics.map(\.message)
        #expect(messages.contains { $0.contains("The helper `check` calls itself, directly or through another helper") }, "\(messages)")
    }

    @Test("An assertion takes one unlabeled condition", arguments: [
        ("assert(value == 1)", false),
        ("Swift.assert(value == 1)", false),
        ("assert(value == 1, \"message\")", true),
        ("Swift.assert(value == 1, \"message\")", true)
    ])
    func oneArgumentRule(statement: String, refused: Bool) throws {
        let file = Parser.parse(source: """
            @TLAModel struct Asserting {
                private(set) var value = 0

                @Process private static func run() async throws {
                    try await write()
                }

                @Step private mutating func write() {
                    value = 1
                    \(statement)
                }
            }
            """)
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let mark = try #require(model.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        _ = try MacroExpansionHost.ModelMacro.expansion(of: mark, providingMembersOf: model, conformingTo: [], in: context)
        let messages = context.diagnostics.map(\.message)
        if refused {
            #expect(messages.contains("Write `assert(condition)` with a Boolean condition."), "\(messages)")
        } else {
            #expect(messages.isEmpty, "\(messages)")
        }
    }
}
