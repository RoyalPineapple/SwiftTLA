import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
import SwiftSyntax
import SwiftParser
@testable import SwiftTLA
import SwiftTLAMacros

@Suite(.serialized) struct StateExprArithmeticTests {
    @Test func parseArithmetic() throws {
        #expect(ModelParser.decodeStateExpr(try parseSpecTestExpression("x + 5")) == StateExpr.add(.variable("x"), .value(.int(5))))
        #expect(ModelParser.decodeStateExpr(try parseSpecTestExpression("x - 3")) == StateExpr.subtract(.variable("x"), .value(.int(3))))
        #expect(ModelParser.decodeStateExpr(try parseSpecTestExpression("x * 2")) == StateExpr.multiply(.variable("x"), .value(.int(2))))
        #expect(ModelParser.decodeStateExpr(try parseSpecTestExpression("x / 4")) == StateExpr.swiftQuotient(.variable("x"), .value(.int(4))))
        #expect(ModelParser.decodeStateExpr(try parseSpecTestExpression("x % 7")) == StateExpr.swiftRemainder(.variable("x"), .value(.int(7))))
    }
}
