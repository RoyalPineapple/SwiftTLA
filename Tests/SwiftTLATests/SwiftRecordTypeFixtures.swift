import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
@testable import SwiftTLAModelExpansion
import Testing

func swiftRecordMetadata(_ declarations: String, owner: String = "Model") throws -> SourceTypeMetadata {
    let source = Parser.parse(source: "struct \(owner) { \(declarations) }")
    let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
    return try SourceDeclarationTypes.metadata(in: model.memberBlock.members, enums: [])
}
