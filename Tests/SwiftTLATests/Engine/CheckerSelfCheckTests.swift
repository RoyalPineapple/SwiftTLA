@_spi(Checking) import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model supplies the answers for every ordering of each graph's arrivals and checks the verdict
/// against an independent enumeration of paths.
struct CheckerSelfCheckTests {
    private typealias Machine = CheckerSelfCheck.Machine

    private func check(_ configuration: CheckerSelfCheck.Configuration) throws {
        let machine = try Machine.makeMachine(configuration: configuration)
        let all = Set(Machine.Property.allCases)
        let safety = try all.subtracting(machine.temporalProperties(checking: all).keys)
        let result = try machine.checkReport(properties: safety, checkDeadlock: false, maximumStates: 10_000)
        guard case .exhausted = result.outcome else {
            Issue.record("Checker did not finish cleanly on \(configuration)\n\(result)")
            return
        }
    }

    @Test("Check all one-state graphs, labels, starts and deadlock policies")
    func oneState() throws {
        for mask in 0..<32 {
            try check(.init(size: 1, edges: mask & 1, initial: (mask >> 1) & 1, bad: (mask >> 2) & 1,
                            goal: (mask >> 3) & 1, deadlock: mask >= 16, budget: 1))
        }
    }

    @Test("An initial state can loop or reach a failing terminal state", arguments: [1, 2])
    func branching(budget: Int) throws {
        try check(.init(size: 2, edges: 3, initial: 1, bad: 2, goal: 2, deadlock: true, budget: budget))
    }
}
