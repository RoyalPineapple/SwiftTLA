import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

struct SupersededFieldIdentityTests {
    @Test("The lowered action reads the second of two equal writes to one field")
    func readsLatestBinder() throws {
        let source = """
            @TLAModel struct RepeatedField {
                private(set) var value: Int = 0
                private(set) var result: Int = 0

                @Action mutating func advance() {
                    value = 7
                    value = 7
                    result = value + 1
                }
            }
            """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let compilation = try ModelSourceCompiler.parseForExpansion(declaration).model
        let id = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "advance" }).id
        let field = try #require(compilation.program.layout.variables.first { $0.declaration.name == "value" }).id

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
    }
}
