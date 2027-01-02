import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct CompilerEngineTLCTests {
    @Test("TLC agrees with declaration-order placement and the first repeated cycle suffix", .enabled(if: pinnedTLCIsInstalled))
    func checksDependencyOrder() throws {
        typealias Model = SwiftTLAEngineModels.DependencyOrder
        // Declarations 2 and 1 can be placed. The remaining walk enters the cycle at 4 after declaration 3.
        let configuration = Model.Configuration(dependencies: [[2], [], [4], [5], [4]])
        let scenario = CheckRequest<Model>("ordering and cycle", configuration: configuration,
            checking: Set(Model.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "DependencyOrder", id: "dependency-order")
    }

    @Test("TLC agrees with exact root closure, repeated edges and dependency-first post-order", .enabled(if: pinnedTLCIsInstalled))
    func checksPostOrderClosure() throws {
        typealias Model = SwiftTLAEngineModels.PostOrderClosure
        // Root 3 was already entered through 1; node 4 is unreachable. The repeated edge to 2 still has its own ID.
        let configuration = Model.Configuration(successors: [[2, 2, 3], [3], [], []], roots: [1, 3])
        let scenario = CheckRequest<Model>("root closure", configuration: configuration,
            checking: Set(Model.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "PostOrderClosure", id: "post-order-closure")
    }
}
