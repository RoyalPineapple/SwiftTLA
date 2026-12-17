import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLACompilerSupport

/// `Transfer.debit(from: 3, to: 5)` is the record `[tag |-> "debit", from |-> 3, to |-> 5]`. Both payload values are
/// integers, so only the field names tell the declared order from another one.
struct VariantCaseLiteralTests {
    private static let transfer = CompiledValueType.named("Transfer")
    private static let declaredFields = ["tag", "from", "to"]

    @Test("A record that builds an enum case has the case's own tag field and payload fields in declared order", arguments: [
        ["tag", "to", "from"],
        ["tag", "from", "amount"],
        ["kind", "from", "to"],
        ["tag", "from"]
    ], [false, true])
    func misplacedFieldsAreRejected(fields: [String], typed: Bool) throws {
        let checker = try TypeChecker(inputs: Self.types().resolve(in: Pipeline.lower(Self.specification)))
        let declared = Self.literal(Self.declaredFields, typed: typed)
        #expect(try checker.resolutionScope(declared, expected: Self.transfer).resultType == Self.transfer)
        #expect(throws: CompilationDiagnostic.self) {
            try checker.resolutionScope(Self.literal(fields, typed: typed), expected: Self.transfer)
        }
    }

    @Test("A specialized program does not publish an enum case whose payload fields were exchanged after checking")
    func exchangedPayloadIsNotPublished() throws {
        var storage = try Self.specialized()
        _ = try IRProgram(sealing: storage)
        var replaced = 0
        storage.behavior = storage.behavior.map { root in
            guard root.resultType == Self.transfer else { return root }
            replaced += 1
            return IRExpr(operation: .recordLiteral(["tag", "to", "from"]), resultType: root.resultType, children: root.children)
        }
        try #require(replaced > 0)
        #expect(throws: CompilationDiagnostic.self) { try IRProgram(sealing: storage) }
    }

    private static let specification = TLASpec(name: "Transfers", variables: [
        .init(name: "last", initialization: .expression(.recordLiteral(.init(orderedFields: [
            .init(name: "tag", value: .value(.string("debit"))),
            .init(name: "from", value: .int(3)),
            .init(name: "to", value: .int(5))
        ], nativeType: transfer))), origin: .source)
    ], actions: [], invariants: [])

    private static func types() throws -> SourceTypeResolver {
        let source = "enum Model { enum Transfer: Hashable { case debit(from: Int, to: Int); case credit(from: Int, to: Int) } }"
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(EnumDeclSyntax.self))
        return .init(metadata: try SourceDeclarationTypes.metadata(in: model.memberBlock.members))
    }

    private static func specialized() throws -> IRProgram.Storage {
        let inputs = try types().resolve(in: Pipeline.lower(specification))
        var checker = try TypeChecker(inputs: inputs)
        return try specialize(checker.checkProgram(), inputs: inputs)
    }

    private static func literal(_ fields: [String], typed: Bool) -> IRExpr {
        let values: [IRExpr] = [.value(.string("debit")), .value(.integer(3)), .value(.integer(5))]
        return .recordLiteral(zip(fields, values).map { .init(name: $0, value: $1) }, type: typed ? transfer : .unknown)
    }
}
