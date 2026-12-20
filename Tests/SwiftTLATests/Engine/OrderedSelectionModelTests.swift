@testable import SwiftTLA
import Testing

struct OrderedSelectionModelTests {
    @Test("the search selects the first satisfying member, and skips all later predicates")
    func checksFirstMatch() throws {
        for matches in [[], [false], [true], [false, true, true], [false, false, false]] {
            let scenario = OrderedSelection.Machine.ValidationScenario.run("choice", configuration: .init(matches: matches),
                checking: Set(OrderedSelection.Machine.Property.allCases), deadlock: nil)
            let graph = try scenario.explore(maximumStates: 100)
            #expect(graph.safetyViolations.isEmpty)
            let selected = graph.transitions.keys.map(\.state).filter(\.finished).map(\.selected)
            #expect(selected == [matches.firstIndex(of: true).map { $0 + 1 } ?? 0])
        }
        var visited: [Int] = []
        let result = try _NativeMachineOperations.choose([1, 2, 3, 4]) { value in
            visited.append(value)
            return value == 2
        }
        #expect(result == 2 && visited == [1, 2])
        #expect(_NativeMachineOperations.distinctMembers([3, 1, 5, 2, 4], orderedBy: { $0 % 2 < $1 % 2 }) == [3, 2])
    }
}
