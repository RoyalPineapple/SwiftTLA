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

        var generated = try QualifiedCheckingAttributeControl.Machine.makeMachine()
        try generated.send(.advance)
        #expect(try generated.violatedInvariants(atLevel: 1) == [.AtMostZero])

        let model = try CompiledModel(contentsOf: testSourceFile("CheckingAttributeBindingFixtures.swift"),
            declarationNamed: "QualifiedCheckingAttributeControl")
        #expect(try model.render().invariantNames.contains("AtMostZero"))
    }

    @Test(arguments: ["Invariant", "Reachable", "Temporal", "Assumption", "Constraint", "Symmetry", "Initial"])
    func rejectsForeignCheckingOwnersBeforeInterpretingTheProperty(_ name: String) throws {
        let source = """
        @TLAModel struct ForeignCheckingAttributeControl {
            var value: Int = 0
            @CompilerFixtures.\(name) var atMostZero: Bool { value == 0 }
            @Action("advance") mutating func advance() { value = 1 }
        }
        """
        let reason = "Use @\(name) or @SwiftTLAMacros.\(name)."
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
