import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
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
}
