import Foundation
import SwiftParser
import SwiftSyntax
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

func fixtureDeclaration(of model: String, in file: String) throws -> any DeclGroupSyntax {
    let fixture = testSourceFile(file)
    let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
    let matchingDeclarations: [any DeclGroupSyntax] = source.statements.compactMap { statement in
        if let modelEnum = statement.item.as(EnumDeclSyntax.self), modelEnum.name.text == model { return modelEnum }
        if let modelStruct = statement.item.as(StructDeclSyntax.self), modelStruct.name.text == model { return modelStruct }
        return nil
    }
    guard matchingDeclarations.count == 1, let declaration = matchingDeclarations.first else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return declaration
}

/// The generated source of each named machine member of the model `model` declared in the fixture file `file`.
func generatedMemberSources(of model: String, in file: String) throws -> [String: String] {
    let declaration = try fixtureDeclaration(of: model, in: file)
    return generatedMemberSources(try fixtureMachineMembers(declaration))
}

func fixtureMachineMembers(_ declaration: any DeclGroupSyntax) throws -> [DeclSyntax] {
    var emitter = SwiftEmitter(model: try ModelSourceCompiler.parseForExpansion(declaration).model)
    return try emitter.machineMembers()
}

func generatedMemberSources(_ declarations: [DeclSyntax]) -> [String: String] {
    var members: [String: String] = [:]
    for member in declarations {
        let name = member.as(FunctionDeclSyntax.self)?.name.text ?? member.as(StructDeclSyntax.self)?.name.text
        guard let name else { continue }
        members[name, default: ""] += member.description
    }
    return members
}

/// Match stored record fields even when a generated struct uses a different name.
func recordShapes(in declaration: some SyntaxProtocol) -> [Set<String>] {
    declaration.tokens(viewMode: .sourceAccurate).compactMap { token in
        guard token.tokenKind == .keyword(.struct), let record = token.parent?.as(StructDeclSyntax.self) else { return nil }
        let fields = record.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
            .filter { !$0.modifiers.contains { $0.name.text == "static" } }
            .flatMap(\.bindings).compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text }
        return Set(fields.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "`")) })
    }
}
