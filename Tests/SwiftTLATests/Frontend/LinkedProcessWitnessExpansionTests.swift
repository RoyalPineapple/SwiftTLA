import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLAGateCore
import Testing
@testable import SwiftTLAModelExpansion

struct LinkedProcessWitnessExpansionTests {
    @Test func returningProcedureWitnessPreservesItsResultType() throws {
        let source = Parser.parse(source: """
            @_TLAProcessWitness private mutating func fetch() async throws -> Bool {
                return try await inventory.reserve()
            }
            """)
        let procedure = try #require(source.statements.first?.item.as(FunctionDeclSyntax.self))
        let attribute = try #require(procedure.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let items = try MacroExpansionHost.ProcessWitnessMacro.expansion(of: attribute, providingBodyFor: procedure, in: context)
        let witness = try #require(items.compactMap { $0.item.as(FunctionDeclSyntax.self) }.first)
        #expect(witness.signature.returnClause?.type.trimmedDescription == "Bool")
        #expect(witness.signature.parameterClause.parameters.map(\.type.trimmedDescription) == ["any Self._SwiftTLAService_inventory"])
        #expect(witness.body?.statements.first?.item.as(ReturnStmtSyntax.self)?.expression != nil)
        #expect(items.last?.trimmedDescription == "SwiftTLA._unavailableProcessCall()")
        #expect(context.diagnostics.isEmpty)
    }

    // Swift diagnoses statements following return. Keep the original program
    // here to test the lexical witness and the reachable plan independently.
    @Test func unreachableAwaitIsCheckedWithoutAllocatingAReplyWire() throws {
        let source = Parser.parse(source: """
            @TLAModel
            struct UnreachableLinkedWitnessStore {
                @Linked(capacity: 1) var inventory = Inventory()
                @Linked(capacity: 1) var spare = Inventory()
                private(set) var reserved = false
                private(set) var answered = false

                @Process private mutating func buy() async throws {
                    reserved = try await inventory.reserve()
                    answered = true
                    return;
                    reserved = try await spare.reserve()
                }

                @Invariant var atomicCompletion: Bool { !reserved || answered }
                @Reachable var complete: Bool { answered && reserved }
            }
            """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.witnessServices == ["inventory", "spare"])
        let plan = try #require(checked.process?.plan)
        #expect(plan.turns.compactMap { $0.call?.role } == ["inventory"])

        let context = BasicMacroExpansionContext()
        let buy = try #require(model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.first)
        let process = try #require(buy.attributes.first?.as(AttributeSyntax.self))
        let items = try MacroExpansionHost.ProcessMacro.expansion(of: process, providingBodyFor: buy, in: context)
        let witness = try #require(items.compactMap { $0.item.as(FunctionDeclSyntax.self) }.first)
        let parameters = witness.signature.parameterClause.parameters
        #expect(parameters.map(\.type.trimmedDescription) == ["any Self._SwiftTLAService_inventory", "any Self._SwiftTLAService_spare"])
        let spare = try #require(parameters.last)
        #expect(witness.body?.statements.last?.trimmedDescription == "reserved = try await \(spare.firstName.text).reserve()")

        let attribute = try #require(model.attributes.first?.as(AttributeSyntax.self))
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: model, conformingTo: [], in: context)
        let expansion = members.map(\.trimmedDescription).joined(separator: "\n")
        #expect(context.diagnostics.isEmpty)
        #expect(expansion.contains("_SwiftTLAService_spare"))
        #expect(expansion.contains("_awaits_inventory"))
        #expect(!expansion.contains("_awaits_spare"))
        #expect(expansion.components(separatedBy: "returningFrom:").count == 2)
    }
}
