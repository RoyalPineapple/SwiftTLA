import SwiftTLAExport
import enum SwiftTLAGateCore.Gate
import enum SwiftTLAGateCore.GateRule
import Foundation
import SwiftDiagnostics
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
        // The foreign mark is on line 3.
        let refused = [GateRefusal(.foreignModelWord, line: 3)]
        let result = Gate.check(source: source, file: "ForeignCheckingAttributeControl.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map { GateRefusal($0.rule, line: $0.line) } == refused)
        #expect(try gateRefusals(in: source) == refused)
        #expect(throws: SourceParseDiagnostic.self) {
            try CompiledModel(source: source, declarationNamed: "ForeignCheckingAttributeControl")
        }
        let file = Parser.parse(source: source)
        let declaration = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        #expect(members.isEmpty)
        #expect(context.diagnostics.map(\.diagMessage.diagnosticID) == [GateRule.foreignModelWord.messageID])
    }
}
