import SwiftTLAExport
import Foundation
import SortAlgorithmsExampleModel
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import ModelRunSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct PrimitiveChoiceProcessBindingTests {
    @Test func qualifiedChoiceRetainsTheDomainAndLabelledHelper() throws {
        let starts = try QualifiedChoiceBindingModel.initialMachines()
        #expect(Set(starts.map(\.value)) == [0, 1])
        for start in starts {
            let successors = try start.successors(for: .choose)
            #expect(Set(successors.map(\.value)) == [2, 4, 7])
        }
        let model = try fixtureDeclaration(of: "QualifiedChoiceBindingModel", in: "PrimitiveChoiceProcessBindingFixtures.swift")
        let module = try checkedModel(source: model.description, declaration: "QualifiedChoiceBindingModel").exported()
        #expect(module.identifiers.actions.values.contains("choose"))
    }

    @Test(arguments: ["let choice = try #oneOf([2, 4]); value = choice", "if try #oneOf([false, true]) { value = 7 }"])
    func anOwnFunctionNamedOneOfLeavesTheWordAlone(_ body: String) throws {
        let element = body.hasPrefix("let") ? "Int" : "Bool"
        let result = element == "Int" ? "7" : "true"
        let source = """
        @TLAModel struct OwnChoiceName {
            private(set) var value: Int = 0
            private func oneOf(_ values: [\(element)]) -> \(element) { \(result) }
            @Action mutating func choose() throws { \(body) }
        }
        """
        let module = try checkedModel(source: source, declaration: "OwnChoiceName").exported()
        #expect(module.identifiers.actions.values.contains("choose"))
    }

    @Test(arguments: [
        ("let choice = try oneOf([2, 4]); value = choice", "oneOf", "`oneOf` is now `#oneOf`: write `try #oneOf(values)`."),
        ("let choice = try SwiftTLA.oneOf([2, 4]); value = choice", "SwiftTLA.oneOf",
         "`oneOf` is now `#oneOf`: write `try #oneOf(values)`."),
        ("try require(value == 0); value = 1", "require", "`require` is now `#when`: write `try #when(condition)`."),
        ("value = choose(from: Set([1, 2])) { $0 > 1 }", "choose",
         "`choose` is now `#choose`: write `#choose(from: members) { test }`.")
    ])
    func anOldFunctionSpellingNamesItsWord(_ body: String, _ token: String, _ reason: String) throws {
        let source = """
        @TLAModel struct OldChoiceSpelling {
            var value: Int = 0
            @Action mutating func step() throws { \(body) }
        }
        """
        try requiresRejection(source, model: "OldChoiceSpelling", token: token, reason: reason)
    }

    @Test func anOldStartingValueSpellingNamesItsWord() throws {
        let source = """
        @TLAModel struct OldStartSpelling {
            var value: Int = anyOf([0, 1])
            @Action mutating func step() { value = 2 }
        }
        """
        try requiresRejection(source, model: "OldStartSpelling", token: "anyOf",
            reason: "`anyOf` is now `#anyOf`: write `#anyOf(values)`.")
    }

    @Test func aliasedLibraryProgressPreservesPendingAndCompletion() throws {
        var machine = try ProgressAliasBindingModel(configuredWith: .init())
        #expect(try machine.enabledActions() == [.advance])
        try machine.step(.advance)
        #expect(machine.value == 1)
        #expect(try machine.enabledActions() == [.advance])
        try machine.step(.advance)
        #expect(machine.value == 1)
        #expect(try machine.enabledActions() == [.finish])
        try machine.step(.finish)
        #expect(machine.value == 2)
    }

    @Test(arguments: [false, true])
    func aUserProgressTypeDoesNotSupplyProcessContinuations(throughAlias: Bool) throws {
        let written = throughAlias ? "Retry" : "Progress<Void>"
        let source = """
            @TLAModel struct ProgressAliasBindingModel {
                enum Progress<Value> {
                    case pending
                    static func completed() -> Self { .pending }
                }
                typealias Retry = Progress<Void>
                private(set) var value = 0
                @Process private static func run() async throws { try await advance() }
                @Step private mutating func advance() -> \(written) {
                    value = 1
                    return .completed()
                }
            }
            """
        try requiresRejection(source, model: "ProgressAliasBindingModel", token: written, reason: "'Progress' is declared in this scope.")
    }

    @Test("The original merge comparison advances on true, false and absent without changing the array frame")
    func mergeSortOptionalContinuations() throws {
        let cases: [([Int], MergeSort.Action, MergeSort.Action)] = [
            ([1, 2], .takeLeft, .takeRight), ([2, 1], .takeRight, .takeLeft)
        ]
        for (input, first, second) in cases {
            var machine = try MergeSort(configuredWith: .init(input: input))
            try machine.step(.startMerge)
            for next in [first, second, .copyBack] {
                try #require(try machine.enabledActions() == [.compare])
                let before = machine
                let successors = try machine.successors(for: .compare)
                try #require(successors.count == 1)
                try machine.step(.compare)
                #expect(machine.snapshot == successors[0].snapshot)
                #expect(machine.snapshot != before.snapshot)
                #expect(machine.items == before.items)
                #expect(machine.output == before.output)
                #expect(machine.width == before.width)
                #expect(machine.low == before.low && machine.middle == before.middle && machine.high == before.high)
                #expect(machine.left == before.left && machine.right == before.right && machine.copied == before.copied)
                #expect(try machine.enabledActions() == [next])
                if next != .copyBack { try machine.step(next) }
            }
            #expect(machine.output == [1, 2])
        }
    }

    @Test("An explicit present lookup selects either continuation")
    func immediateOptionalLookup() throws {
        typealias Machine = OptionalLookupTurn
        for key in [1, 2] {
            var machine = try Machine(validating: .init(key: key, flags: [1: true, 2: false], choices: 0, total: 0))
            let first: OptionalLookupTurn.Action = key == 1 ? .takeLeft : .takeRight
            let expected: [(OptionalLookupTurn.Action, String, Int, Int)] = [
                (.choose, key == 1 ? "takeLeft" : "takeRight", 0, 4),
                (first, "choose", 1, key == 1 ? 5 : 6),
                (.choose, "takeRight", 1, key == 1 ? 5 : 6),
                (.takeRight, "choose", 2, key == 1 ? 7 : 8),
                (.choose, "finish", 2, key == 1 ? 7 : 8),
                (.finish, "Done", 2, key == 1 ? 7 : 8)
            ]
            for (action, position, choices, total) in expected {
                #expect(try machine.enabledActions() == [action])
                let arrivals = try machine.successors(for: action)
                try #require(arrivals.count == 1)
                try machine.step(action)
                #expect(machine.snapshot == arrivals[0].snapshot)
                let projected = try machine.formalProjection(of: machine.snapshot)
                #expect(projected.entries.map(\.token.description) == ["choices", "flags", "key", "position", "total"])
                let pc = try #require(TLAStateProjection.Token(validating: "position"))
                #expect(projected.value(for: pc) == .string(position))
                #expect(machine.choices == choices && machine.total == total)
            }
        }
    }

    #if os(macOS) || os(Linux)
    @Test("A reached missing key stops the process")
    func missingOptionalLookupStops() async {
        expectTrap(.unwrap, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try OptionalLookupTurn(validating: .init(
                key: 3, flags: [1: true, 2: false], choices: 0, total: 0))
            try atTrap { try machine.step(.choose) }
        })
    }
    #endif

    @Test("The client rejects ambiguous optional lookups and retains values used after a branch")
    func rejectsUnsupportedOptionalClientForms() throws {
        let source = try String(contentsOf: testSourceFile("OptionalLookupTurnFixtures.swift"), encoding: .utf8)
        let client = """
            @main struct Client {
                static func main() throws {
                    var machine = try OptionalLookupTurn(validating: .init(
                        key: 1, flags: [1: true, 2: false], choices: 0, total: 0))
                    try machine.step(.choose)
                    print(machine.total)
                }
            }
            """
        let passing = try runExternalGeneratedConsumer(files: [("OptionalLookupTurn.swift", source), ("Client.swift", client)])
        try #require(passing.status == 0, "\(passing.output)")
        #expect(passing.output.split(whereSeparator: \.isNewline).last == "4")

        let opaque = source.replacingOccurrences(of: ".some(flags[key]!)", with: "flags[key]")
        let reason = "Return `nil`, a Boolean expression, or `.some(value)`"
        try requiresRejection(opaque, model: "OptionalLookupTurn", token: "flags[key]", reason: reason)
        let rejected = try runExternalGeneratedConsumer(files: [("OptionalLookupTurn.swift", opaque), ("Client.swift", client)])
        #expect(rejected.status != 0, "\(rejected.output)")
        #expect(rejected.output.contains(reason), "\(rejected.output)")

        let retained = source.replacingOccurrences(of: "await takeLeft()", with: "await takeLeft()\n                try await observe(left)")
            .replacingOccurrences(of: "    @Step private func finish() {}", with: """
                @Step private mutating func observe(_ result: Bool) { if result { total += 10 } }
                @Step private func finish() {}
            """)
        let observer = client.replacingOccurrences(of: "try machine.step(.choose)", with: """
            try machine.step(.choose)
            try machine.step(.takeLeft)
            try machine.step(.observe)
            """)
        _ = try CompiledModel(source: retained, declarationNamed: "OptionalLookupTurn")
        let accepted = try runExternalGeneratedConsumer(files: [("OptionalLookupTurn.swift", retained), ("Client.swift", observer)])
        try #require(accepted.status == 0, "\(accepted.output)")
        #expect(accepted.output.split(whereSeparator: \.isNewline).last == "15")
    }

    private func requiresRejection(_ source: String, model: String, token: String, reason: String) throws {
        do {
            _ = try CompiledModel(source: source, declarationNamed: model)
            Issue.record("The source compiler interpreted an unrelated declaration as a model primitive")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.source == token)
            #expect(diagnostic.message.contains(reason))
        }
        let file = Parser.parse(source: source)
        let declaration = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first { $0.name.text == model })
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        #expect(members.isEmpty)
        #expect(context.diagnostics.contains { $0.message.contains(reason) })
    }
}
