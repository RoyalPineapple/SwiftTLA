import Testing
@testable import SwiftTLAModelExpansion
import SwiftSyntax
import SwiftParser
@testable import SwiftTLA
import SwiftTLAMacros

@Suite(.serialized) struct DefinePhaseGeneratedModelTests {
    @Test("#spec retains definitions in the authored PlusCal define section")
    func keepsDefinePhaseDeclaration() throws {
        let plusCal = try syntaxSpecification(DefinePhaseGeneratedModel.self, in: "SpecParserFixtures.swift").render().plusCalBundle().root.tla
        let define = try #require(plusCal.range(of: "define {"))
        let visible = try #require(plusCal.range(of: "Visible == TRUE"))
        #expect(define.lowerBound < visible.lowerBound)
    }
}
