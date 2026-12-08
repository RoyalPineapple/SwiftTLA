import Testing
@testable import SwiftTLA
import SwiftTLAMacros

@TLAModel
private struct BoundedRecursiveCall {
    static var spec: TLASpec {
        #spec("BoundedRecursiveCall") {
            let result = Var<Int>("result")
            Variable(result, 7)
            SwiftTLA.Action("advance") {
                result.becomes(Expr<Int>(StateExpr.letIn([
                    LocalOperator("CountDown", parameters: ["remaining"], body: StateExpr.if(
                        StateExpr.variable("remaining") == 0,
                        then: 0,
                        else: StateExpr.variable("Step").applying(StateExpr.variable("remaining") - 1))),
                    LocalOperator("Step", parameters: ["next"], domain: StateExpr.integerRange(0, 0),
                        body: StateExpr.variable("CountDown").applying(StateExpr.variable("next")))
                ], StateExpr.variable("CountDown").applying(2))))
            }
        }
    }
}

@Suite struct RecursiveFunctionDomainTests {
    @Test("Recursive calls check the callee's domain before entering its body")
    func checksDomainAcrossRecursiveCalls() throws {
        let compilation = try syntaxSpecification(BoundedRecursiveCall.self, in: "RecursiveFunctionDomainTests.swift")
        let runtime = CompiledRuntime(compilation: compilation)
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "advance"))
        #expect(throws: EvalError.recursiveArgumentOutsideDomain) {
            try runtime.successors(for: action, from: initial)
        }
        var compiledFailures: [NativeMachineEvaluationError] = []
        do {
            try _visitNativeInitialBranch {
                _ = try runtime.successors(for: action, from: initial)
            } onEvaluationFailure: { compiledFailures.append($0) }
        } catch {
            Issue.record("A logical recursive-domain failure escaped branch recovery: \(error)")
        }
        #expect(compiledFailures == [.functionArgumentOutsideDomain])
        var machine = try BoundedRecursiveCall.makeMachine()
        let before = machine.state
        #expect(throws: NativeMachineEvaluationError.functionArgumentOutsideDomain) {
            try machine.send(.advance)
        }
        var nativeFailures: [NativeMachineEvaluationError] = []
        try _visitNativeInitialBranch {
            try machine.send(.advance)
        } onEvaluationFailure: { nativeFailures.append($0) }
        #expect(nativeFailures == [.functionArgumentOutsideDomain])
        #expect(machine.state == before)
    }
}
