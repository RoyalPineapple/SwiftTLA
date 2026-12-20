import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct CompilerEngineTLCTests {
    @Test("TLC agrees with declaration-order placement and the first repeated cycle suffix", .enabled(if: pinnedTLCIsInstalled))
    func checksDependencyOrder() throws {
        typealias Model = SwiftTLAEngineModels.DependencyOrder
        // Declarations 2 and 1 can be placed. The remaining walk enters the cycle at 4 after declaration 3.
        let configuration = Model.Configuration(dependencies: [[2], [], [4], [5], [4]])
        let scenario = Model.Machine.ValidationScenario.run("ordering and cycle", configuration: configuration,
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "DependencyOrder", id: "dependency-order")
    }

    @Test("TLC agrees with certification of a plan and its first declaration-order error", .enabled(if: pinnedTLCIsInstalled))
    func checksInitializationCertificate() throws {
        typealias Model = SwiftTLAEngineModels.InitializationCertificate
        // Every initializer's reads are available, but entry 2 initializes 3 before the already-ready 2.
        let configuration = Model.Configuration(count: 3, declared: 3,
            entries: [(1, [], false, true), (3, [1], false, true), (2, [1], false, true)])
        let scenario = Model.Machine.ValidationScenario.run("certificate ordering", configuration: configuration,
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "InitializationCertificate", id: "initialization-certificate")
    }

    @Test("TLC agrees with exact root closure, repeated edges and dependency-first post-order", .enabled(if: pinnedTLCIsInstalled))
    func checksPostOrderClosure() throws {
        typealias Model = SwiftTLAEngineModels.PostOrderClosure
        // Root 3 was already entered through 1; node 4 is unreachable. The repeated edge to 2 still has its own ID.
        let configuration = Model.Configuration(successors: [[2, 2, 3], [3], [], []], roots: [1, 3])
        let scenario = Model.Machine.ValidationScenario.run("root closure", configuration: configuration,
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "PostOrderClosure", id: "post-order-closure")
    }

    @Test("TLC agrees with value numbering of shared expressions, uses, and costs", .enabled(if: pinnedTLCIsInstalled))
    func checksValueNumbering() throws {
        typealias Model = SwiftTLAEngineModels.ValueNumbering
        // Expressions 2 and 3 share the same ordered child classes; root 2 reuses its class. Node 5 is unreachable.
        let configuration = Model.Configuration(code: [1, 1, 1, 2, 0], children: [[2, 3], [4, 4], [4, 4], [], []], roots: [1, 2])
        let scenario = Model.Machine.ValidationScenario.run("shared expressions", configuration: configuration,
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "ValueNumbering", id: "value-numbering")
    }

    @Test("TLC agrees with visible symbol folding and the first qualified-name clash", .enabled(if: pinnedTLCIsInstalled))
    func checksVisibleSymbols() throws {
        typealias Model = SwiftTLAEngineModels.VisibleSymbols
        // Module 1 exposes atom 1. Module 2 already declares 3!1 before importing the atom under namespace 3.
        let configuration = Model.Configuration(atomCount: 3, chains: [[], [1], [2], [3], [3, 1]],
            locals: [[2], [3, 5]], edges: [[], [(1, 4)]])
        let scenario = Model.Machine.ValidationScenario.run("qualified name clash", configuration: configuration,
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "VisibleSymbols", id: "visible-symbols")
    }
}
