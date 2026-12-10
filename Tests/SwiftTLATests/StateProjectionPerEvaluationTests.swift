import Foundation
import Testing
import SwiftParser
import SwiftSyntax
import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

@Suite("State projection per evaluation")
struct StateProjectionPerEvaluationTests {
    private func generatedFunctions() throws -> [String: String] {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("StateProjectionPerEvaluationFixtures.swift")
        let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "ProjectedStatePerEvaluationModel" })
        var emitter = NativeSwiftEmitter(model: try TLASpecVerifier.parseAndVerify(declaration))
        var functions: [String: String] = [:]
        for member in try emitter.machineMembers() {
            guard let function = member.as(FunctionDeclSyntax.self) else { continue }
            functions[function.name.text, default: ""] += function.description
        }
        return functions
    }

    @Test("Dump")
    func dump() throws {
        let functions = try generatedFunctions()
        let text = functions.sorted { $0.key < $1.key }.map { "// MARK: \($0.key)\n\($0.value)" }.joined(separator: "\n\n")
        try text.write(toFile: ProcessInfo.processInfo.environment["DUMP_PATH"] ?? "/dev/null", atomically: true, encoding: .utf8)
    }
}
