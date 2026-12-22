import SwiftTLAGateCore
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

/// A step body and an action body follow one rule for the names they read, checked by the gate's expression reader.
struct StepNameScopeTests {
    private static func model(_ member: String) -> String {
        """
        @TLAModel struct M {
            private(set) var value = 0
            @TLAName("m") @Process private static func run() async throws { try await advance() }
            @Step private mutating func advance() { value = 1 }
            \(member)
        }
        """
    }

    private static func macroDiagnostics(_ source: String) throws -> [String] {
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        _ = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        return context.diagnostics.map(\.message)
    }

    @Test("A step and an action that read a global are refused with the same message by the macro and the driver",
          arguments: ["@Step private mutating func advance() { value = probeGlobal }",
                      "@Action mutating func read() { value = probeGlobal }"])
    func globalRead(member: String) throws {
        var source = Self.model(member)
        if member.contains("@Step") { source = source.replacingOccurrences(of: "@Step private mutating func advance() { value = 1 }\n", with: "") }
        let message = "`probeGlobal` is not a property, parameter or `let` of this model."
        #expect(try Self.macroDiagnostics(source).contains(message))
        do {
            _ = try CompiledModel(source: source, declarationNamed: "M")
            Issue.record("The driver accepted a read of a global")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message == message)
        }
    }

    @Test("Another type's static var in a step body is left to the module check, which refuses it")
    func staticOfAnotherType() throws {
        let source = Self.model("").replacingOccurrences(of: "value = 1", with: "value = ProbeShared.counter")
        let module = Gate.check(source: "enum ProbeShared { static var counter = 0 }\n" + source, file: "M.swift")
        #expect(!module.diagnostics.isEmpty)
        #expect(module.models.isEmpty)
    }
}
