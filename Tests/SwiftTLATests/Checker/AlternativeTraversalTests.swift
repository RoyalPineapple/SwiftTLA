import SwiftTLACompilerSupport
import Foundation
@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import Testing

@Suite("Alternative traversal")
struct AlternativeTraversalTests {
    @Test("Execution limits remain distinct from model evaluation errors")
    func operationalErrorsAreNotModelFailures() {
        let operational: [NativeMachineEvaluationError] = [
            .recursionDepthExceeded(1),
            .collectionCardinalityOverflow(.integerRange, operands: [0, Int.max]),
            .collectionCardinalityOverflow(.functionSet, operands: [63, 2]),
            .powerSetTooLarge(actualCount: 63, maximumCount: 62),
            .nonEnumerableSequenceDomain, .nonEnumerableIntegerDomain, .nonEnumerableStringDomain
        ]
        let modelFailures: [NativeMachineEvaluationError] = [
            .noMatchingCase, .noSatisfyingChoice, .integerOverflow(.summation, operands: [Int.max, 1]),
            .divisionByZero, .negativeModuloDivisor(-1), .indexOutOfBounds(index: 3, count: 2),
            .invalidSequenceDomain(keys: [2]), .emptySequence, .functionArgumentOutsideDomain,
            .tupleIndexOutsideDomain(3), .recordFieldUnavailable("missing"),
            .invalidRandomSubsetCount(-1), .emptyRandomElementDomain
        ]
        for failure in operational { #expect(!failure.isModelEvaluationFailure, "\(failure)") }
        for failure in modelFailures { #expect(failure.isModelEvaluationFailure, "\(failure)") }
    }
}
