import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct DefinitionDeclarationOrderTests {
    @Test("a dependency first, the first ready definition next, instance readers last")
    func ordersDefinitionsAroundInstances() throws {
        // 1 needs 3, 2 needs nothing, 3 needs 2: the scan places 2, then 3, then 1.
        #expect(try ExportGraph.definitionOrder(dependencies: [[3], [], [2]], readsInstance: [false, false, false])
            == .init(beforeInstances: [2, 3, 1], afterInstances: []))
        // 1 reads an instance and 2 needs it: both come after the instances, 1 first.
        #expect(try ExportGraph.definitionOrder(dependencies: [[], [1], []], readsInstance: [true, true, false])
            == .init(beforeInstances: [3], afterInstances: [1, 2]))
        // A definition before the instances that needs one after them can never be placed.
        #expect(try ExportGraph.definitionOrder(dependencies: [[], [1], []], readsInstance: [true, false, false])
            == .init(unplaced: [2]))
        // A cycle, and everything that waits for it, is listed in declaration order.
        #expect(try ExportGraph.definitionOrder(dependencies: [[2], [1], [], [1]], readsInstance: [false, false, false, false])
            == .init(unplaced: [1, 2, 4]))
        #expect(try ExportGraph.definitionOrder(dependencies: [[1]], readsInstance: [false]) == .init(unplaced: [1]))
    }
}
