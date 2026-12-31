import SwiftTLAExport
import enum SwiftTLAGateCore.Gate
import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct CheckingAttributeBindingTests {
    @Test func theQualifiedSwiftTLAMarkerRegistersTheReachedViolation() throws {
        var swift = QualifiedCheckingAttributeControl()
        swift.advance()
        #expect(!swift.atMostZero)

        var generated = try QualifiedCheckingAttributeControl(configuredWith: .init())
        try generated.send(.advance)
        #expect(try generated.violatedInvariants(atLevel: 1) == [.AtMostZero])

        let source = try String(contentsOf: testSourceFile("CheckingAttributeBindingFixtures.swift"), encoding: .utf8)
        let exported = try checkedModel(source: source, declaration: "QualifiedCheckingAttributeControl").exported()
        #expect(exported.configuration.contains("INVARIANT AtMostZero"))
        #expect(exported.tla.contains("AtMostZero == value = 0"))
    }

    @Test(arguments: ["Invariant", "Reachable", "Temporal", "Assumption", "Constraint", "Symmetry"])
    func rejectsForeignCheckingOwnersBeforeInterpretingTheProperty(_ name: String) throws {
        let source = """
        @TLAModel struct ForeignCheckingAttributeControl {
            private(set) var value: Int = 0
            @CompilerFixtures.\(name) var atMostZero: Bool { value == 0 }
            @Action mutating func advance() { value = 1 }
        }
        """
        let reason = "Use @\(name) or @SwiftTLAMacros.\(name)."
        let result = Gate.check(source: source, file: "ForeignCheckingAttributeControl.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map(\.message) == [reason])
        do {
            _ = try CompiledModel(source: source, declarationNamed: "ForeignCheckingAttributeControl")
            Issue.record("An unrecognized owner silently dropped the checking declaration")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.source == "@CompilerFixtures.\(name)")
            #expect(diagnostic.message == reason)
        }
        let file = Parser.parse(source: source)
        let declaration = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        #expect(members.isEmpty)
        #expect(context.diagnostics.contains { $0.message.contains(reason) })
    }
}
