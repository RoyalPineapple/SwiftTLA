import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct IsolationCounter {
    private(set) var value: Int = 0

    @Action("advance") mutating func advance() throws {
        try require(value < 2)
        value += 1
    }

    @Invariant("belowThree") var belowThree: Bool { value < 3 }
}

public nonisolated struct CounterObservation: Sendable {
    public let reachedValues: [Int]
    public let valueAfterSend: Int
    public let propertyHeld: Bool
    public let sendMatchedTransition: Bool
}

private enum ProbeError: Error { case didNotExhaust }

private nonisolated func runCheck<Machine: StateMachine>(
    _ machine: Machine, property: Machine.Property
) throws -> CheckReport<Machine> {
    try machine.checkReport(properties: [property], checkDeadlock: false, maximumStates: 4)
}

public nonisolated func observeCounter() throws -> CounterObservation {
    var machine = try IsolationCounter.Machine.makeMachine()
    let start = machine.snapshot
    let report = try runCheck(machine, property: .belowThree)
    guard case .exhausted(let graph) = report.outcome else { throw ProbeError.didNotExhaust }

    try machine.send(.advance)
    let checkedSuccessor = graph.transitions[start]?.first { $0.action == .advance }
    return CounterObservation(
        reachedValues: graph.transitions.keys.map { $0.state.value }.sorted(),
        valueAfterSend: machine.state.value,
        propertyHeld: report.selectionSummary == .metWithinScope && report.propertyResults[.belowThree]?.observed == .satisfied,
        sendMatchedTransition: checkedSuccessor?.target == machine.snapshot
    )
}
