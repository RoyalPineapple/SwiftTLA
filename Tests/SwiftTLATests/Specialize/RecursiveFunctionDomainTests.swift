import CompilerFixtures
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

@TLAModel(.fixture)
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
