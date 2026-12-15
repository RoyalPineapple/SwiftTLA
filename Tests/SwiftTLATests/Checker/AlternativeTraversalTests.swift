import SwiftTLACompilerSupport
import Foundation
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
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
        let undistributed = IRAction.and(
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

    @Test("An execution limit or a missing context is not a model failure; every other evaluation error is")
    func operationalErrorsAreNotModelFailures() {
        let operational: [NativeMachineEvaluationError] = [
            .recursionDepthExceeded(1), .checkingContextRequired,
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

    @Test("An alternative's successors reach the consumer only when it finishes, so an execution limit inside it withholds them")
    func executionLimitWithholdsUnfinishedAlternative() throws {
        let machine = try AlternativeYieldThenLimitModel.Machine.makeMachine()
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        var delivered: [Int] = []
        // Selection 1 yields 1 and finishes. Selection 2 yields 2, then its other branch exceeds the
        // call depth before the selection finishes: 2 is never delivered. The selections run in hash order
        // (only CHOOSE and replay sort), so 1 is delivered only when it runs first.
        #expect(throws: NativeMachineEvaluationError.recursionDepthExceeded(_NativeMachineOperations.maximumRecursiveDepth)) {
            _ = try machine.visitSuccessors(for: .pick, checking: &context) { successor in
                delivered.append(successor.state.result)
                return true
            }
        }
        #expect(delivered == [1] || delivered.isEmpty, "\(delivered)")
    }

    @Test("A consumer's error passes through a pending model failure without being classified as one")
    func consumerErrorIsNotAModelFailure() throws {
        let machine = try EitherBranchDivisionFailureModel.Machine.makeMachine()
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        var classified = 0
        // The first branch fails by division by zero; the consumer then rejects the second branch's successor.
        #expect(throws: NativeMachineEvaluationError.emptySequence) {
            try machine.visitValidationOutcomes(checking: &context) { _, _ in
                throw NativeMachineEvaluationError.emptySequence
            } onEvaluationFailure: { _, _ in
                classified += 1
                return true
            }
        }
        #expect(classified == 0)
    }

    @Test("Alternatives are emitted as straight-line Swift with a typed buffer, not through a generic visitor")
    func alternativesAreStraightLine() throws {
        let compiled = try compiledFixture(AlternativeYieldThenLimitModel.self, in: "AlternativeTraversalTests.swift")
        let machine = try #require(try compiled.nativeMembers().compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let visitor = try #require(machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_visitUpdates0" })
        let body = Self.normalized(visitor.description)
        #expect(!body.contains("visitAlternatives") && !body.contains("visitConditional"))
        let alternative = Self.normalized("""
            do {
            try _actionPart
            } catch let failure as NativeMachineEvaluationError where failure.isModelEvaluationFailure {
            if _firstFailure == nil { _firstFailure = failure }
            }
            for _update in _branchUpdates { try emit(_update) }
            """).split(separator: "\n")
        // Each alternative: visit with the buffer as its consumer, keep the first model failure, then deliver.
        for line in alternative { #expect(body.contains(line)) }
        #expect(body.contains("var _branchUpdates: [_Updates] = []"))
        #expect(body.contains("_branchUpdates.removeAll(keepingCapacity: true)"))
        #expect(body.contains("{ _branchUpdates.append($0) }"))
        #expect(body.contains("if let _firstFailure { throw _firstFailure }"))
        // The existential iterates its domain as stored, unsorted, with its binder as the loop variable: the order of
        // successors does not change the graph.
        #expect(!body.contains(".sorted(by:"))
        #expect(body.split(separator: "\n").contains { $0.hasPrefix("for ") && $0.contains(" in ") && !$0.contains("_update") })
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// One selection yields a successor and finishes; the other yields one and then exceeds the call depth.
@TLAModel
private enum AlternativeYieldThenLimitModel: Sendable {
    struct State {
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "AlternativeYieldThenLimitModel") { state in
            let endless = LetRec("Endless", taking: Int.self, { (recursion: LocalRecursion<Int, Int>, number: WithValue<Int>) in
                recursion(number.expr)
            }, in: { recursion in recursion(0) })
            Do(Action.pick) {
                With(IntRange(1, through: 2)) { selected in
                    Either {
                        Assign(state.result, to: selected)
                    } or: {
                        Guard(selected == 2)
                        Assign(state.result, to: endless)
                    }
                }
            }
        }
    }
}
