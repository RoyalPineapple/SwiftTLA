@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct SystemInitialProductTests {
    @Test("a system starts from the ordered product of its members' different initial domains")
    func startsFromEveryCombination() throws {
        let left = try TwoInitialChoices.Machine.initialMachines().map(\.state.value)
        let right = try ThreeInitialChoices.Machine.initialMachines().map(\.state.value)
        let expected = left.flatMap { l in right.map { r in [l, r] } }
        let actual = try InitialProductSystem.Machine.initialMachines().map { machine in
            let model = try machine._systemModel()
            return [model.left.value, model.right.value]
        }
        #expect(actual == expected)
        let model = try InitialProductSystem.Machine.makeMachine()._systemModel()
        #expect(expected.contains([model.left.value, model.right.value]))
    }
}
