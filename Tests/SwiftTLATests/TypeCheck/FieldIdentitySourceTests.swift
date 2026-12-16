import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLACompiler
import SwiftTLA

struct FieldIdentitySourceTests {
    @Test func anAuthoredReadNamesItsLatestWriteAndKeepsTheEntryReadSeparate() throws {
        let text = try String(contentsOf: testSourceFile("CompileOnlyModelFactsFixtures.swift"), encoding: .utf8)
        let file = Parser.parse(source: text)
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let compilation = try ModelSourceCompiler.parseAndVerify(model)
        let action = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "tick" })
        let plan = try #require(compilation.fieldIdentityPlans[action.id])
        let count = VariableID(ordinal: 0)
        let ready = VariableID(ordinal: 1)
        let seen = VariableID(ordinal: 2)
        let result = VariableID(ordinal: 3)
        #expect(plan.entryReads == [count, ready])
        #expect(plan.deferredCollectionWrites == [1: .insert])
        #expect(plan.terminal == [count: 0, seen: 1, result: 2, ready: 3])
        #expect(plan.markers[count] == "_SwiftTLAField0")
        #expect(plan.markers[result] == "_SwiftTLAField3")
        let writes = plan.rows.compactMap { row -> NativeFieldIdentityPlan.Write? in
            guard case .write(let write) = row else { return nil }
            return write
        }
        #expect(writes.map(\.value) == [
            .add(.read(.entry(count)), .integer(1)),
            .insert(.read(.entry(seen)), .read(.write(count, 0))),
            .read(.write(count, 0)),
            .lessThan(.read(.write(count, 0)), .integer(3))
        ])
        #expect(writes.allSatisfy { !$0.path.isEmpty && $0.length > 0 })
        #expect(Set(writes.map(\.path)).count == writes.count)
    }
}
