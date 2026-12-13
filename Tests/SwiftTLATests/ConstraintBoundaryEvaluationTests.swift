import SwiftTLA
import Testing

struct ConstraintBoundaryEvaluationTests {
    @Test("The excluded successor x=3 still exposes the reached division by zero")
    func reportsFailureOnExcludedSuccessor() throws {
        let machine = try BoundaryDivision.Machine.makeMachine()
        let failure = MachineActionEvaluationFailure(action: BoundaryDivision.Action.divide, reason: .divisionByZero)
        #expect(throws: failure) {
            try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 20)
        }
    }
}
