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
    var emitter = SwiftEmitter(model: try ModelSourceCompiler.parseForExpansion(declaration).model)
    var members: [String: String] = [:]
    for member in try emitter.machineMembers() {
        let name = member.as(FunctionDeclSyntax.self)?.name.text ?? member.as(StructDeclSyntax.self)?.name.text
        guard let name else { continue }
        members[name, default: ""] += member.description
    }
    return members
}
