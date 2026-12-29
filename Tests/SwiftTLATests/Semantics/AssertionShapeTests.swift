@testable import CheckFixtures
import SwiftTLA
import Testing

struct AssertionShapeTests {
    @Test("Every assertion shape compiles, and a check of each model finds no false assertion")
    func everyShapeHolds() throws {
        #expect(try ReachabilityGraph(initialMachines: IfArmAssertionModel.initialMachines(), maximumStates: 16)
            .safetyViolations.isEmpty)
        #expect(try ReachabilityGraph(initialMachines: SwitchArmAssertionModel.initialMachines(), maximumStates: 16)
            .safetyViolations.isEmpty)
        #expect(try ReachabilityGraph(initialMachines: HelperAssertionModel.initialMachines(), maximumStates: 16)
            .safetyViolations.isEmpty)
        #expect(try ReachabilityGraph(initialMachines: EnablednessAssertionModel.initialMachines(), maximumStates: 16)
            .safetyViolations.isEmpty)
        #expect(try ReachabilityGraph(initialMachines: FamilyAssertionModel.initialMachines(), maximumStates: 16)
            .safetyViolations.isEmpty)
    }
}
