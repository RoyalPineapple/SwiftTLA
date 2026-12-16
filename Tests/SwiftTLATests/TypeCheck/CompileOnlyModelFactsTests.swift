import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLACompiler

struct CompileOnlyModelFactsTests {
    @Test func witnessesUseResolvedFieldsAndExcludeShadowingLocals() throws {
        let source = try String(contentsOf: testSourceFile("CompileOnlyModelFactsFixtures.swift"), encoding: .utf8)
        let declaration = try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let compilation = try ModelSourceCompiler.parseAndVerify(declaration)
        let facts = compilation.swiftAssumptions
        #expect(facts.fields.map(\.source.name) == ["count", "ready", "seen", "result"])
        let step = try #require(facts.steps.first)
        #expect(facts.steps.count == 1)
        #expect(step.uses.count == 5)
        #expect(step.uses.allSatisfy { $0.action == "tick" && !$0.path.isEmpty && $0.length > 0 })
        #expect(Set(step.uses.map(\.path)).count == step.uses.count)

        let members = try SwiftBackend.members(for: compilation)
        let storage = try #require(members.compactMap { $0.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_swiftTLACheck_Storage" })
        let body = storage.body?.description ?? ""
        #expect(body.contains(#"SwiftTLA._checkModelFieldTypes(\Self.count, \State.count)"#))
        #expect(body.contains(#"SwiftTLA._checkModelWritableFieldType(\Self.count, SwiftTLA.TLAValue.IntegerLiteralType.self)"#))
        let checks = try #require(members.compactMap { $0.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_swiftTLACheck_Action\(step.id.ordinal)" })
        let checkBody = checks.body?.description ?? ""
        #expect(checkBody.contains(#"SwiftTLA._checkModelSetInsertion(\Self.seen, \Self.count)"#))
        #expect(checkBody.contains(#"SwiftTLA._checkModelCopy(\Self.result, \Self.count)"#))
        #expect(checkBody.contains(#"SwiftTLA._checkModelIntegerComparison(\Self.ready, \Self.count, 3)"#))
    }

    @Test func aModelWithCompileOnlyWitnessesSendsNormally() throws {
        var machine = try CompileOnlyModelFacts.Machine.makeMachine()
        try machine.send(.tick)
        #expect(machine.state.count == 1)
        #expect(machine.state.seen == [0, 1])
        #expect(machine.state.result == 1)
        #expect(machine.state.ready)
    }
}
