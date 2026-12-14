import SwiftTLA
import Testing

@Suite("Seen states keep their IDs and edges across growth of the seen-state table")
struct SeenStateTableTests {
    private typealias Grid = SeenStateGrid

    @Test("every grid point is discovered once, in breadth-first order, and every edge names its target's ID")
    func gridAcrossTableGrowth() throws {
        let side = 150
        let checks = ModelChecks<Grid.Machine.Property>(properties: [], checkDeadlock: false)
        var ids: [Int: Int] = [:]
        var points: [(x: Int, y: Int)] = []
        var edges: [(source: Int, action: Grid.Machine.Action, target: Int)] = []
        let summary = try MachineValidator.run(initialMachines: [try Grid.Machine.makeMachine()],
            maximumStates: side * side, checking: checks, stopOnViolation: false) { event in
            switch event {
            case .state(let id, let snapshot, _, _, _):
                let point = (x: snapshot.state.x, y: snapshot.state.y)
                #expect(id == points.count)
                #expect(ids.updateValue(id, forKey: point.x * side + point.y) == nil)
                points.append(point)
            case .edge(let source, let action, let target):
                edges.append((source, action, target))
            default:
                break
            }
        }
        #expect(summary.completion == .exhausted)
        #expect(summary.states == side * side && points.count == side * side)
        #expect(summary.edges == 2 * side * (side - 1) && edges.count == summary.edges)
        // Breadth first: a point's level is x + y, and levels never decrease in ID order.
        #expect(zip(points, points.dropFirst()).allSatisfy { $0.x + $0.y <= $1.x + $1.y })
        for edge in edges {
            let from = points[edge.source]
            let expected = edge.action == .right ? (from.x + 1) * side + from.y : from.x * side + from.y + 1
            #expect(ids[expected] == edge.target)
        }
    }
}
