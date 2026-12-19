import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import SwiftSyntax
import SwiftParser
@testable import SwiftTLA
import SwiftTLAMacros

@Suite(.serialized) struct StateExprRangeTests {

    @Test("half-open formal domains exclude the upper bound and can be empty at Int.min")
    func halfOpenDomain() throws {
        let ordinary = 0..<3
        #expect(ordinary.upperBound == 3)
        for (low, high, members) in [(2, 5, [2, 3, 4]), (5, 2, []), (Int.min, Int.min, []),
                                    (Int.max - 1, Int.max, [Int.max - 1])] {
            let range = Expr(low)..<Expr(high)
            #expect(try compiledValue(range.stateExpr, values: []) == .set(Set(members.map(TLAValue.int))))
        }
    }
}
