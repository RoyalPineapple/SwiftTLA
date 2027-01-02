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

    private static func step(_ body: String) -> String {
        model("").replacingOccurrences(of: "value = 1", with: body)
    }

    @Test("A step that reads a global var or a global let gets the gate's refusal from the macro and the driver",
          arguments: ["value = probeGlobal", "value = limit"])
    func bareGlobal(body: String) throws {
        let source = Self.step(body)
        let name = body.replacingOccurrences(of: "value = ", with: "")
        let message = "`\(name)` is not a property, parameter or `let` of this model."
        #expect(try Self.macroDiagnostics(source).contains(message))
        do {
            _ = try CompiledModel(source: source, declarationNamed: "M")
            Issue.record("The driver accepted a read of a global")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message == message)
        }
        let module = Gate.check(source: "var probeGlobal = 0\nlet limit = 3\n" + source, file: "M.swift")
        #expect(module.diagnostics.map(\.message).contains(message))
    }

    /// An action may call helpers the macro reads only with the whole target, so the build plugin's module check
    /// refuses the global, at the read.
    @Test("An action that reads a global is refused by the module check")
    func actionGlobal() throws {
        let source = "var probeGlobal = 0\n" + Self.model("@Action mutating func read() { value = probeGlobal }")
        let read = try #require(source.range(of: "probeGlobal }"))
        let offset = source[..<read.lowerBound].utf8.count
        let module = Gate.check(source: source, file: "M.swift")
        #expect(module.diagnostics.contains {
            $0.message == "`probeGlobal` is not a property, parameter or `let` of this model." && $0.span.utf8.contains(offset)
        }, "\(module.diagnostics)")
        #expect(module.models.isEmpty)
    }

    @Test("A step that calls a free function is left to the module check, which refuses it")
    func freeFunction() throws {
        let source = Self.step("value = clamp(value)")
        #expect(try Self.macroDiagnostics(source).isEmpty)
        let module = Gate.check(source: "func clamp(_ x: Int) -> Int { x }\n" + source, file: "M.swift")
        #expect(!module.diagnostics.isEmpty)
        #expect(module.models.isEmpty)
    }

    @Test("Another type's static var in a step body is left to the module check, which refuses it")
    func staticOfAnotherType() throws {
        let source = Self.model("").replacingOccurrences(of: "value = 1", with: "value = ProbeShared.counter")
        let module = Gate.check(source: "enum ProbeShared { static var counter = 0 }\n" + source, file: "M.swift")
        #expect(!module.diagnostics.isEmpty)
        #expect(module.models.isEmpty)
    }
}
