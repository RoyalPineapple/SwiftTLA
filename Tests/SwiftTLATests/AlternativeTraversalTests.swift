import SwiftTLACompilerSupport
import Foundation
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
import Testing

@Suite("Alternative traversal")
struct AlternativeTraversalTests {
    @Test("Single-candidate choices preserve each yield and failure, and propagate a consumer error")
    func singleCandidateChoices() throws {
        var visited: [Int] = []
        var emitted: [Int] = []
        let failures = try _NativeMachineOperations.visitCandidates([0, 1, 2, 3, 4], emit: { emitted.append($0) }) { choice -> Int? in
            visited.append(choice)
            if choice == 0 { return nil }
            if choice.isMultiple(of: 2) { throw NativeMachineEvaluationError.divisionByZero }
            return 7
        }
        #expect(visited == [0, 1, 2, 3, 4])
        #expect(emitted == [7, 7])
        #expect(failures == [.divisionByZero, .divisionByZero])
        visited.removeAll()
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            _ = try _NativeMachineOperations.visitCandidates([1, 2], emit: { _ in
                throw NativeMachineEvaluationError.divisionByZero
            }) { choice -> Int? in
                visited.append(choice)
                return choice
            }
        }
        #expect(visited == [1])
    }

    @Test("Nested alternatives retain source order after normalization")
    func nestedAlternativeOrder() {
        let leaves = (1...4).map { ActionExpr.assign(.named("value"), .int($0)) }
        let leftNested = ActionExpr.or(.or(.or(leaves[0], leaves[1]), leaves[2]), leaves[3])
        let rightNested = ActionExpr.or(leaves[0], .or(leaves[1], .or(leaves[2], leaves[3])))
        for source in [leftNested, rightNested] {
            #expect(ActionNormalization.branches(of: source) == leaves)
        }
    }

    @Test("Compiled actions require branchwise continuations before emission")
    func branchwiseContinuation() throws {
        let variable = VariableID(ordinal: 0)
        let undistributed = CompiledActionExpr.and(
            .or(.unchanged(variable), .unchanged(variable)),
            .unchanged(variable)
        )
        do {
            try undistributed.verifyBranchwiseContinuation(at: "actions.pick.body")
            Issue.record("An undistributed compiled action must not reach either emitter")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidFormalDeclaration)
            #expect(diagnostic.stage == .lowering)
        }
        let source = ActionExpr.and(
            .or(.assign(.named("value"), .int(1)), .assign(.named("value"), .int(2))),
            .guard_(.bool(true))
        )
        let compilation = try canonicalTestSpec(
            variables: [("value", .value(.int(0)))], actions: [("pick", source, [])]
        ).compile()
        let lowered = try #require(compilation.semantics.behavior.actions.first)
        try lowered.body.verifyBranchwiseContinuation(at: "actions.pick.body")
    }

    @Test("Logical failures preserve updates and execution limits stop alternatives")
    func mixedOutcomes() {
        var emitted: [Int] = []
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try _NativeMachineOperations.visitAlternatives([0, 1], emit: { emitted.append($0) }) { alternative, emit in
                try emit(alternative)
                try emit(alternative == 0 ? 0 : 2)
                if alternative == 0 { throw NativeMachineEvaluationError.divisionByZero }
            }
        }
        #expect(emitted == [0, 0, 1, 2])

        let count = Int.bitWidth - 1
        let operations: [(NativeMachineEvaluationError, () throws -> Void)] = [
            (.nonEnumerableIntegerDomain, { _ = try _NativeMachineOperations.integerSet() }),
            (.nonEnumerableSequenceDomain, { _ = try _NativeMachineOperations.sequenceSet(Set([1])) }),
            (.powerSetTooLarge(actualCount: count, maximumCount: Int.bitWidth - 2),
             { _ = try _NativeMachineOperations.powerSet(Set(0..<count)) }),
            (.collectionCardinalityOverflow(.integerRange, operands: [0, Int.max]),
             { _ = try _NativeMachineOperations.integerRange(0, Int.max) }),
            (.collectionCardinalityOverflow(.functionSet, operands: [count, 2]),
             { _ = try _NativeMachineOperations.functionSet(Set(0..<count), Set([0, 1])) })
        ]
        for (failure, operation) in operations {
            var visited: [Int] = []
            var emitted: [Int] = []
            #expect(throws: failure) {
                try _NativeMachineOperations.visitAlternatives([0, 1], emit: { emitted.append($0) }) { alternative, emit in
                    visited.append(alternative)
                    if alternative == 0 { try operation() }
                    try emit(alternative)
                }
            }
            #expect(visited == [0])
            #expect(emitted.isEmpty)
        }
    }

    @Test("An output callback error is not treated as a model failure")
    func callbackFailure() {
        var visited: [Int] = []
        #expect(throws: NativeMachineEvaluationError.noMatchingCase) {
            try _NativeMachineOperations.visitAlternatives([0, 1], emit: { (_: Int) in
                throw NativeMachineEvaluationError.noMatchingCase
            }) { alternative, emit in
                visited.append(alternative)
                try emit(alternative)
                if alternative == 0 { throw NativeMachineEvaluationError.divisionByZero }
            }
        }
        #expect(visited == [0])
    }
}
