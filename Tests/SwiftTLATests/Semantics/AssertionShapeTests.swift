@testable import CheckFixtures
import SwiftTLA
import Testing

struct AssertionShapeTests {
    @Test("Every assertion shape compiles, and a check of each model finds no false assertion")
    func everyShapeHolds() throws {
        #expect(try ReachabilityGraph(initialMachines: IfArmAssertionModel.Machine.initialMachines(), maximumStates: 16)
            .safetyViolations.isEmpty)
        #expect(try ReachabilityGraph(initialMachines: SwitchArmAssertionModel.Machine.initialMachines(), maximumStates: 16)
            .safetyViolations.isEmpty)
        #expect(try ReachabilityGraph(initialMachines: HelperAssertionModel.Machine.initialMachines(), maximumStates: 16)
            .safetyViolations.isEmpty)
        #expect(try ReachabilityGraph(initialMachines: EnablednessAssertionModel.Machine.initialMachines(), maximumStates: 16)
            .safetyViolations.isEmpty)
        #expect(try ReachabilityGraph(initialMachines: FamilyAssertionModel.Machine.initialMachines(), maximumStates: 16)
            .safetyViolations.isEmpty)
    }
}
