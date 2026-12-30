/// One ordered set of initial configurations for both native and TLC termination checks.
package struct CheckerBatch {
    package typealias Input = (size: Int, edges: Int, initial: Int, bad: Int, goal: Int,
                               deadlock: Bool, budget: Int, withholdConfirmation: Bool)

    package let id: String
    package let inputs: [Input]

    // Preserve the actual instance order, even when two batches have the same state total.
    package func record(_ kind: String, states: Int) {
        let rows = inputs.map { c in
            "\(c.size).\(c.edges).\(c.initial).\(c.bad).\(c.goal).\(c.deadlock ? 1 : 0).\(c.budget).\(c.withholdConfirmation ? 1 : 0)"
        }
        print("Checker batch \(kind) \(id) \(states) \(rows.joined(separator: ","))")
    }
}

package func checkerBatches() -> [CheckerBatch] {
    var result: [CheckerBatch] = []
    for size in 1...2 {
        let masks = 0..<(1 << size)
        // A batch fixes the edge mask and the low half or high half of the possible initial sets.
        for edges in 0..<(1 << (size * size)) {
            for start in stride(from: 0, to: masks.count, by: 2) {
                var inputs: [CheckerBatch.Input] = []
                for initial in start..<(start + 2) {
                    for bad in masks {
                        for goal in masks {
                            for deadlock in [false, true] {
                                for budget in 1...size {
                                    inputs.append((size: size, edges: edges, initial: initial, bad: bad,
                                                   goal: goal, deadlock: deadlock, budget: budget,
                                                   withholdConfirmation: false))
                                }
                            }
                        }
                    }
                }
                result.append(CheckerBatch(id: "checker-\(size)-\(edges)-\(start)", inputs: inputs))
            }
        }
    }
    return result
}
