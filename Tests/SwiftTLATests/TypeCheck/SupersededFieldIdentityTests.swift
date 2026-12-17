import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

struct SupersededFieldIdentityTests {
    @Test("The emitted step uses the second of two equal writes to one field")
    func rejectsSupersededBinder() throws {
        let source = """
            @TLAModel struct RepeatedField {
                var value: Int = 0
                var result: Int = 0

                @Action("advance") mutating func advance() {
                    value = 7
                    value = 7
                    result = value + 1
                }
            }
            """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let compilation = try ModelSourceCompiler.parseAndVerify(declaration)
        let id = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "advance" }).id
        let field = try #require(compilation.program.layout.variables.first { $0.declaration.name == "value" }).id
        let plan = try #require(compilation.fieldIdentityPlans[id])
        #expect(plan.terminal[field] == 1)

        let actual = compilation.program[id]
        var definitions: [(definition: IRDefinition, rhs: IRExpr)] = []
        var rest = actual.body
        while case .define(let definition, let rhs, let child) = rest {
            definitions.append((definition, rhs))
            rest = child
        }
        try #require(definitions.count == 3)
        let first = definitions[0].definition.binder
        let latest = definitions[1].definition.binder
        let sum = definitions[2].rhs
        #expect(first != latest)
        #expect(definitions.prefix(2).map(\.definition.target) == [field, field])
        #expect(definitions.prefix(2).map { $0.rhs.operation } == [.value(.integer(7)), .value(.integer(7))])
        try #require(sum.operation == .add && sum.children.count == 2)
        try #require(sum.children[0].operation == .boundValue(latest))

        let members = try SwiftBackend.members(for: compilation)
        let machine = try #require(members.compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let step = try #require(machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_step\(id.ordinal)" })
        #expect(step.body?.description.contains("SwiftTLA._nativeFieldAdd(_write1,") == true)

        var replacements = 0
        let stale = compilation.program.behavior.actions.checkingOperands { action in
            guard action.id == id else { return (action.bindings, action.body) }
            return action.traverse(mode: .rewrite, observe: { _, _ in }) { expression, _, _ in
                guard expression == sum else { return expression }
                replacements += 1
                let earlier = IRExpr(operation: .boundValue(first), resultType: sum.children[0].resultType, children: [])
                return .init(operation: sum.operation, resultType: sum.resultType, children: [earlier, sum.children[1]])
            }
        }
        try #require(replacements == 1)
        do {
            _ = try SwiftEmitter(model: compilation).fieldIdentityStep(stale[id.ordinal], plan: plan, name: "advance")
            Issue.record("The emitter accepted an earlier equal-valued write as the latest binder")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .compilationIdentityMismatch)
            #expect(diagnostic.path == "native.action.advance.fieldIdentity")
            #expect(diagnostic.actual == "an operand does not use the latest preceding write to slot \(field.ordinal)")
        }
    }
}
