import Foundation
import SwiftParser
import SwiftSyntax
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

/// The generated source of each named machine member of the model `model` declared in the fixture file `file`.
func generatedMemberSources(of model: String, in file: String, relativeTo testFile: String = #filePath) throws -> [String: String] {
    let fixture = URL(fileURLWithPath: testFile).deletingLastPathComponent().appendingPathComponent(file)
    let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
    guard let declaration = source.statements.compactMap({ $0.item.as(EnumDeclSyntax.self) })
        .first(where: { $0.name.text == model }) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    var emitter = NativeSwiftEmitter(model: try TLASpecVerifier.parseAndVerify(declaration))
    var members: [String: String] = [:]
    for member in try emitter.machineMembers() {
        let name = member.as(FunctionDeclSyntax.self)?.name.text ?? member.as(StructDeclSyntax.self)?.name.text
        guard let name else { continue }
        members[name, default: ""] += member.description
    }
    return members
}
