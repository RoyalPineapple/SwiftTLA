import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLACompiler

func generatedSwiftDigest(in members: [DeclSyntax]) throws -> String {
    let witness = try #require(members.compactMap { $0.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
        .first { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "_swiftTLAGeneratedSwift" })
    let getter = try #require(witness.accessorBlock?.getterBody)
    let returned = try #require(getter.last?.item.as(ReturnStmtSyntax.self)?.expression?.as(TupleExprSyntax.self))
    return try #require(returned.elements.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue)
}
