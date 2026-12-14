import Testing
@testable import SwiftTLAModelExpansion
import SwiftSyntax
import SwiftParser
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

@Suite(.serialized) struct FormalDefinitionFidelityMacroTests {
    @Test func macroExpansionRetainsFormalDefinition() throws {
        #expect(try syntaxSource(FormalDefinitionFidelityMacro.self, in: "ModelParserFixtures.swift").formalOperatorDefinitions.map(\.name) == ["Refines"])
        _ = try syntaxSpecification(FormalDefinitionFidelityMacro.self, in: "ModelParserFixtures.swift")
    }
}
