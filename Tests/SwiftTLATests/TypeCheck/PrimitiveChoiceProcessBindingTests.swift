import Foundation
import SortAlgorithmsExampleModel
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct PrimitiveChoiceProcessBindingTests {
    @Test func qualifiedChoiceRetainsTheDomainAndLabelledHelper() throws {
        let starts = try QualifiedChoiceBindingModel.Machine.initialMachines()
        #expect(Set(starts.map(\.state.value)) == [0, 1])
        for start in starts {
            let successors = try start.successors(for: .choose)
            #expect(Set(successors.map(\.state.value)) == [2, 4, 7])
        }
        let module = try CompiledModel(source: fixture(), declarationNamed: "QualifiedChoiceBindingModel").render()
        #expect(module.actions.contains { $0.sourceName == "choose" })
    }

    @Test(arguments: ["let choice = oneOf([2, 4]); value = choice", "if oneOf([false, true]) { value = 7 }"])
    func aVisibleChoiceMethodDoesNotBecomeNondeterministic(_ body: String) throws {
        let element = body.hasPrefix("let") ? "Int" : "Bool"
        let result = element == "Int" ? "7" : "true"
        let source = """
        @TLAModel struct ShadowedChoice {
            var value: Int = 0
            private func oneOf(_ values: [\(element)]) -> \(element) { \(result) }
            @Action("choose") mutating func choose() { \(body) }
        }
        """
        try requiresRejection(source, model: "ShadowedChoice", token: "oneOf", reason: "'oneOf' is declared in this scope.")
    }

    @Test func aLocalNamedSwiftTLADoesNotQualifyTheChoicePrimitive() throws {
        let source = """
        extension Array where Element == Int {
            fileprivate func oneOf(_ values: [Int]) -> Int { 7 }
        }
        @TLAModel struct LocalChoiceOwner {
            var value: Int = 0
            @Action("choose") mutating func choose() throws {
                let SwiftTLA = [0]
                let choice = try SwiftTLA.oneOf([2, 4])
                value = choice
            }
        }
        """
        try requiresRejection(source, model: "LocalChoiceOwner", token: "SwiftTLA.oneOf", reason: "'SwiftTLA' is declared in this scope.")
    }

    @Test func aTypeAliasNamedSwiftTLADoesNotCreateAnInitialDomain() throws {
        let source = """
        @TLAModel struct InitialChoiceOwner {
            enum Other {
                static func anyOf(_ values: [Int]) -> Int { 7 }
            }
            typealias SwiftTLA = Other
            var value: Int = SwiftTLA.anyOf([0, 1])
            @Action("choose") mutating func choose() { value = 2 }
        }
        """
        try requiresRejection(source, model: "InitialChoiceOwner", token: "SwiftTLA.anyOf", reason: "'SwiftTLA' is declared in this scope.")
    }

    @Test func aliasedLibraryProgressPreservesPendingAndCompletion() throws {
        var machine = try ProgressAliasBindingModel.Machine.makeMachine()
        #expect(try machine.enabledActions() == [.advance])
        try machine.send(.advance)
        #expect(machine.state.value == 1)
        #expect(try machine.enabledActions() == [.advance])
        try machine.send(.advance)
        #expect(machine.state.value == 1)
        #expect(try machine.enabledActions() == [.finish])
        try machine.send(.finish)
        #expect(machine.state.value == 2)
    }

    @Test(arguments: [false, true])
    func aUserProgressTypeDoesNotSupplyProcessContinuations(throughAlias: Bool) throws {
        let written = throughAlias ? "Retry" : "Progress<Void>"
        var source = try fixture().replacingOccurrences(of: "typealias Retry = SwiftTLA.Progress<Void>", with: "typealias Retry = Progress<Void>")
        if !throughAlias { source = source.replacingOccurrences(of: "func advance() -> Retry", with: "func advance() -> Progress<Void>") }
        try requiresRejection(source, model: "ProgressAliasBindingModel", token: written, reason: "'Progress' is declared in this scope.")
    }

    @Test func qualifiedAndAliasedFairnessReachTheConfiguredModule() throws {
        let source = try fixture()
        let explicit = source.replacingOccurrences(of: "Rule.strong(.next)", with: "SwiftTLA.FairnessRule<Action>.strong(.next)")
        let implicit = source.replacingOccurrences(of: "SwiftTLA.ActionFairness.weak", with: ".weak")
            .replacingOccurrences(of: "schedule: Rule { Rule.strong", with: "schedule: FairnessRule<Action> { .strong")
        let modules = try [source, explicit, implicit].map {
            try CompiledModel(source: $0, declarationNamed: "QualifiedFairnessBindingModel").render().tlaBundle.root.tla
        }
        #expect(modules[0] == modules[1])
        #expect(modules[0] == modules[2])
        // The action's own fairness is weak; the aliased `@Fairness` rule adds strong fairness of the next step.
        let lines = modules[0].split(separator: "\n")
        #expect(lines.filter { $0.contains("(flip)") }.contains { $0.contains("WF_") })
        #expect(lines.filter { $0.contains("(Next)") }.contains { $0.contains("SF_") })
    }

    @Test func anotherQualifierCannotSelectActionFairness() throws {
        let source = """
        @TLAModel struct ForeignFairnessOwner {
            enum Other { static let weak: ActionFairness = .strong }
            var flag: Bool = false
            @Action("flip", fairness: Other.weak) mutating func flip() { flag = !flag }
        }
        """
        try requiresRejection(source, model: "ForeignFairnessOwner", token: "Other", reason: "Qualify an action's fairness")
    }

    @Test("The original merge comparison advances on true, false and absent without changing the array frame")
    func mergeSortOptionalContinuations() throws {
        let cases: [([Int], MergeSort.Action, MergeSort.Action)] = [
            ([1, 2], .takeLeft, .takeRight), ([2, 1], .takeRight, .takeLeft)
        ]
        for (input, first, second) in cases {
            var machine = try MergeSort.Machine.makeMachine(configuration: .init(input: input))
            try machine.send(.startMerge)
            for next in [first, second, .copyBack] {
                try #require(try machine.enabledActions() == [.compare])
                let before = machine.state
                let successors = try machine.successors(for: .compare)
                try #require(successors.count == 1)
                try machine.send(.compare)
                #expect(machine.snapshot == successors[0].snapshot)
                #expect(machine.state == before)
                #expect(try machine.enabledActions() == [next])
                if next != .copyBack { try machine.send(next) }
            }
            #expect(machine.state.output == [1, 2])
        }
    }

    @Test("An explicit present lookup selects either continuation, and a reached missing key rolls back")
    func immediateOptionalLookup() throws {
        typealias Machine = OptionalLookupTurn.Machine
        for key in [1, 2, 3] {
            var machine = try Machine.makeMachine(.init(key: key, flags: [1: true, 2: false], choices: 0, total: 0))
            let before = machine.snapshot
            if key == 3 {
                #expect(throws: NativeMachineEvaluationError.functionArgumentOutsideDomain) { try machine.send(.choose) }
                #expect(machine.snapshot == before)
                continue
            }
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
                try machine.send(action)
                #expect(machine.snapshot == arrivals[0].snapshot)
                let projected = try machine.formalProjection(of: machine.snapshot)
                #expect(projected.entries.map(\.token.description) == ["choices", "flags", "key", "pc", "total"])
                let pc = try #require(TLAStateProjection.Token(validating: "pc"))
                #expect(projected.value(for: pc) == .string(position))
                #expect(machine.state.choices == choices && machine.state.total == total)
            }
        }
    }

    @Test("The source compiler and real client reject optional lookup ambiguity and escaped control payloads")
    func rejectsUnsupportedOptionalClientForms() throws {
        let source = try String(contentsOf: testSourceFile("OptionalLookupTurnFixtures.swift"), encoding: .utf8)
        let client = """
            @main struct Client {
                static func main() throws {
                    var machine = try OptionalLookupTurn.Machine.makeMachine(.init(
                        key: 1, flags: [1: true, 2: false], choices: 0, total: 0))
                    try machine.send(.choose)
                    print(machine.state.total)
                }
            }
            """
        let passing = try runExternalGeneratedConsumer(files: [("OptionalLookupTurn.swift", source), ("Client.swift", client)])
        try #require(passing.status == 0, "\(passing.output)")
        #expect(passing.output.split(whereSeparator: \.isNewline).last == "4")

        let opaque = source.replacingOccurrences(of: ".some(flags[key]!)", with: "flags[key]")
        let escaped = source.replacingOccurrences(of: "await takeLeft()", with: "await takeLeft()\n                await observe(left)")
            .replacingOccurrences(of: "    func finish() {}", with: "    func observe(_ result: Bool) {}\n    func finish() {}")
        let controls = [
            (opaque, "flags[key]", "Return `nil`, a Boolean expression, or `.some(value)`"),
            (escaped, "left", "Use the result 'left' only in its immediate process condition")
        ]
        for (mutant, token, reason) in controls {
            try requiresRejection(mutant, model: "OptionalLookupTurn", token: token, reason: reason)
            let rejected = try runExternalGeneratedConsumer(files: [("OptionalLookupTurn.swift", mutant), ("Client.swift", client)])
            #expect(rejected.status != 0, "\(rejected.output)")
            #expect(rejected.output.contains(reason), "\(rejected.output)")
        }
    }

    private func fixture() throws -> String {
        try String(contentsOf: testSourceFile("PrimitiveChoiceProcessBindingFixtures.swift"), encoding: .utf8)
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
