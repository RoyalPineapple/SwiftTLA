import Foundation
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
            @Action("choose") mutating func choose() {
                let SwiftTLA = [0]
                let choice = SwiftTLA.oneOf([2, 4])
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
                static func oneOf(_ values: [Int]) -> Int { 7 }
            }
            typealias SwiftTLA = Other
            var value: Int = SwiftTLA.oneOf([0, 1])
            @Action("choose") mutating func choose() { value = 2 }
        }
        """
        try requiresRejection(source, model: "InitialChoiceOwner", token: "SwiftTLA.oneOf", reason: "'SwiftTLA' is declared in this scope.")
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
        let explicit = source.replacingOccurrences(of: "Rule.strong(.flip)", with: "SwiftTLA.FairnessRule<Action>.strong(.flip)")
        let implicit = source.replacingOccurrences(of: "SwiftTLA.ActionFairness.weak", with: ".weak")
            .replacingOccurrences(of: "schedule: Rule { Rule.strong", with: "schedule: FairnessRule<Action> { .strong")
        let modules = try [source, explicit, implicit].map {
            try CompiledModel(source: $0, declarationNamed: "QualifiedFairnessBindingModel").render().tlaBundle.root.tla
        }
        #expect(modules[0] == modules[1])
        #expect(modules[0] == modules[2])
        let fairness = modules[0].split(separator: "\n").filter { $0.contains("(flip)") }
        #expect(fairness.contains { $0.contains("WF_") })
        #expect(fairness.contains { $0.contains("SF_") })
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
