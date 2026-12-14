import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
import SwiftSyntax
import SwiftParser
@testable import SwiftTLA
import SwiftTLAMacros

@Suite(.serialized) struct StateExprVariableTests {
    @Test func parseVariableReferences() throws {
        #expect(ModelParser.decodeStateExpr(try parseSpecTestExpression("x")) == .variable("x"))
        #expect(ModelParser.decodeStateExpr(try parseSpecTestExpression("count")) == .variable("count"))
        #expect(ModelParser.decodeStateExpr(try parseSpecTestExpression("direction")) == .variable("direction"))
    }
}
