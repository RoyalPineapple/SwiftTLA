import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
import SwiftSyntax
import SwiftParser
@testable import SwiftTLA
import SwiftTLAMacros

@Suite(.serialized) struct SourceLiteralParsingTests {
    @Test("escaped source string preserves its formal value")
    func preservesEscapedStringLiteral() throws {
        #expect(
            ModelParser.decodeStateExpr(try parseSpecTestExpression(#""alpha\"beta""#))
                == .value(.string("alpha\"beta"))
        )
    }
}
