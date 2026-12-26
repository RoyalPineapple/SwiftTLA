import Foundation
import SwiftTLA
@testable import SwiftTLAEngineModels

/// SELFCHECK=1 checks `CheckerSelfCheck` on every graph of SIZE states (1 by default) with today's checker, and
/// prints the states, the time, and any graph whose claims break.
enum CheckerSelfCheckRun {
    static func run() throws {
        typealias Machine = CheckerSelfCheck.Machine
        let size = Int(ProcessInfo.processInfo.environment["SIZE"] ?? "1") ?? 1
        let masks = 1 << size
        let properties = Set(Machine.Property.allCases).subtracting(
            try Machine.makeMachine(configuration: .init(size: size, edges: 0, initial: 0, bad: 0, goal: 0,
                deadlock: false, budget: 1)).temporalProperties(checking: Set(Machine.Property.allCases)).keys)
        var graphs = 0
        var states = 0
        var largest = 0
        var failed: [String] = []
        let start = Date()
        for edges in 0..<(1 << (size * size)) {
            for initial in 0..<masks {
                for bad in 0..<masks {
                    for goal in 0..<masks {
                        for deadlock in [false, true] {
                            for budget in 1...size {
                                let machine = try Machine.makeMachine(configuration: .init(size: size, edges: edges,
                                    initial: initial, bad: bad, goal: goal, deadlock: deadlock, budget: budget))
                                let found = try todaysCheck([machine], checking: .init(properties: properties,
                                    checkDeadlock: false), budget: 10_000_000)
                                graphs += 1
                                states += found.states
                                largest = max(largest, found.states)
                                if found.kind != "holds" {
                                    failed.append("edges \(edges) initial \(initial) bad \(bad) goal \(goal) "
                                        + "deadlock \(deadlock) budget \(budget): \(found.line) \(found.trace.suffix(3))")
                                }
                            }
                        }
                    }
                }
            }
        }
        print("size \(size): \(graphs) inputs, \(states) states in all, largest \(largest), "
            + String(format: "%.1f s", Date().timeIntervalSince(start)))
        var byClaim: [String: Int] = [:]
        for line in failed { byClaim[String(line.split(separator: "[").dropFirst().first ?? "?"), default: 0] += 1 }
        print("\(failed.count) failed \(byClaim)" + failed.prefix(5).map { "\n  " + $0.prefix(300) }.joined())
    }
}
