import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct ActionFairnessBindingTests {
    @Test func rejectsAnUnqualifiedOwnerThatSelectsTheOppositeFairness() throws {
        let source = try fixture().replacingOccurrences(of: "fairness: SwiftTLA.ActionFairness.strong", with: "fairness: ActionFairness.weak")
        let reason = "Qualify an action's fairness with `SwiftTLA.ActionFairness`."
        do {
            _ = try CompiledModel(source: source, declarationNamed: "TogglingFairnessModel")
            Issue.record("The source compiler interpreted the file-scope ActionFairness.weak as weak fairness")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.source == "ActionFairness")
            #expect(diagnostic.message == reason)
        }

        let file = Parser.parse(source: source)
        let declaration = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        #expect(members.isEmpty)
        #expect(context.diagnostics.contains { $0.message.contains(reason) })
    }

    @Test func qualifiedAndContextualFairnessApplyToIntermittentlyEnabledActions() throws {
        var machine = try TogglingFairnessModel.Machine.makeMachine()
        #expect(try Set(machine.enabledActions()) == [.toggle, .wait])
        try machine.send(.toggle)
        #expect(try Set(machine.enabledActions()) == [.toggle, .fire])
        try machine.send(.toggle)
        #expect(try Set(machine.enabledActions()) == [.toggle, .wait])

        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 2)
        #expect(conditions.contains { $0.isStrong && $0.matches(.fire) && !$0.matches(.wait) })
        #expect(conditions.contains { !$0.isStrong && $0.matches(.wait) && !$0.matches(.fire) })

        let qualified = try fixture()
        let contextual = qualified
            .replacingOccurrences(of: "fairness: SwiftTLA.ActionFairness.strong", with: "fairness: .strong")
            .replacingOccurrences(of: "fairness: SwiftTLA.ActionFairness.weak", with: "fairness: .weak")
        let modules = try [qualified, contextual].map {
            try CompiledModel(source: $0, declarationNamed: "TogglingFairnessModel").render().tlaBundle.root.tla
        }
        #expect(modules[0] == modules[1])
        let fairness = modules[0].split(separator: "\n")
        #expect(fairness.contains { $0.contains("SF_") && $0.contains("(fire)") })
        #expect(fairness.contains { $0.contains("WF_") && $0.contains("(wait)") })
    }

    private func fixture() throws -> String {
        try String(contentsOf: testSourceFile("ActionFairnessBindingFixtures.swift"), encoding: .utf8)
    }
}
