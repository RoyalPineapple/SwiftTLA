import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLACompiler

func generatedSwiftDigest(in members: [DeclSyntax]) throws -> String {
    try generatedSwiftIdentity(in: members).digest
}

func generatedSwiftIdentity(in members: [DeclSyntax]) throws -> (digest: String, build: ExprSyntax) {
    let witness = try #require(members.compactMap { $0.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
        .first { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "_swiftTLAGeneratedSwift" })
    let getter = try #require(witness.accessorBlock?.getterBody)
    let returned = try #require(getter.last?.item.as(ReturnStmtSyntax.self)?.expression?.as(TupleExprSyntax.self))
    let digest = try #require(returned.elements.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue)
    let build = try #require(returned.elements.dropFirst().first?.expression)
    return (digest, build)
}
