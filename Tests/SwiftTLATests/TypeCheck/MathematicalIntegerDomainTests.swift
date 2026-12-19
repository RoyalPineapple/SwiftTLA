import SwiftTLACompilerSupport
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion

struct MathematicalIntegerDomainTests {
    @Test("a finite graph configuration checks every vertex in each set without enumerating Int")
    func sequenceOfIntegerSetsMembership() throws {
        let domain = StateExpr.sequenceSet(.powerSet(.integerSet))
        let empty: TLAValue = .set([])
        let vertices: TLAValue = .set([.int(.min), .int(.max)])
        #expect(try compiledValue(.in(.value(.tuple([vertices, empty])), domain)) == .bool(true))
        #expect(try compiledValue(.in(.value(.tuple([vertices, .set([.bool(false)])])), domain)) == .bool(false))
        #expect(try compiledValue(.in(.value(.set([vertices])), domain)) == .bool(false))
    }

    @Test("Integer membership and subsets do not enumerate Int")
    func membershipAndEnumeration() throws {
        for value in [Int.min, -1, 0, 1, Int.max] {
            #expect(try evaluateClosed(.in(.int(value), .integerSet)) == .bool(true))
        }
        let values: TLAValue = .set([.int(Int.min), .int(0), .int(Int.max)])
        #expect(try evaluateClosed(.in(.value(values), .powerSet(.integerSet))) == .bool(true))
        let sets = StateExpr.powerSet(.integerSet)
        #expect(try evaluateClosed(.in(.value(.set([values])), .powerSet(sets))) == .bool(true))
        #expect(throws: EvalError.nonEnumerableIntegerDomain) { try evaluateClosed(sets) }
        #expect(try evaluateClosed(.subset(.value(values), .integerSet)) == .bool(true))
        let sorted: TLAValue = .tuple([.int(Int.min), .int(0), .int(Int.max)])
        #expect(try evaluateClosed(.in(.value(sorted), .sequenceSet(.integerSet))) == .bool(true))
        #expect(throws: EvalError.nonEnumerableIntegerDomain) { try evaluateClosed(.integerSet) }
    }
}
