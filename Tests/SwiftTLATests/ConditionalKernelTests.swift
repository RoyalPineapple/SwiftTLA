import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing

@Suite("Conditional transition operation")
struct ConditionalKernelTests {

    @Test("Condition is evaluated once and only its selected branch runs")
    func selectedBranch() throws {
        for selected in [false, true] {
            var evaluations = 0
            var emitted: [Int] = []
            try _NativeMachineOperations.visitConditional({
                evaluations += 1
                return selected
            }, ifTrue: {
                emitted.append(1)
            }, ifFalse: {
                emitted.append(0)
            })
            #expect(evaluations == 1)
            #expect(emitted == [selected ? 1 : 0])
        }
    }

    @Test("A failing condition runs neither branch")
    func conditionFailure() {
        var emitted: [Int] = []
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try _NativeMachineOperations.visitConditional({
                throw NativeMachineEvaluationError.divisionByZero
            }, ifTrue: {
                emitted.append(1)
            }, ifFalse: {
                emitted.append(0)
            })
        }
        #expect(emitted.isEmpty)
    }
}
