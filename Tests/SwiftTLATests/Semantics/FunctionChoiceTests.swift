import SwiftTLA
import Testing

struct FunctionChoiceTests {
    /// Two maps pass the test. The export picks the same one, and TLC checks the same claim on it
    /// (`FunctionChoice ok 2` in Tests/GateTests/Exported.expected).
    @Test("#choose over maps takes the first passing map in the order of formal values")
    func picksTheFirstMapInFormalOrder() throws {
        var machine = try FunctionChoice.Machine.makeMachine()
        try machine.send(.pick)
        #expect(machine.state.pairing[.signerA] == .keyA)
        #expect(machine.state.pairing[.signerB] == .keyB)
        #expect(machine.state.shortest == [.keyA: 1])
        #expect(machine.state.lowest == [.keyA: 1, .keyB: 5])

        let result = try FunctionChoice.Machine.makeMachine()
            .check(properties: [.picksTheFirstInFormalOrder], checkDeadlock: false, maximumStates: 10)
        guard case .exhausted(let graph) = result else {
            Issue.record("The native check found a counterexample: \(result)")
            return
        }
        #expect(graph.safetyViolations.isEmpty)
    }
}
