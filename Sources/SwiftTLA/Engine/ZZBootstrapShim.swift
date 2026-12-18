// TEMPORARY bootstrap shim. Delete it when the engines are regenerated: `scripts/generate-engine-machines.sh` removes
// every file in this folder and writes the engines again from their models, which then declare all of this.
//
// - `SystemScheduling.takesInput(running:)`, `maximumInsideSteps()` and `continuesRun(taken:)` are new decisions of
//   the engine model `Sources/SwiftTLAEngineModels/SystemScheduling.swift`; these are copies of them.
// - `step(_:)` is the one-step primitive of every generated machine (`PublicDispatchMachine`); the engines generated
//   before it still call it `send(_:)`.

extension SystemScheduling {
    static func takesInput(running: Bool) -> Bool {
        !running
    }

    static func maximumInsideSteps() -> Int {
        100_000
    }

    static func continuesRun(taken: Int) -> Bool {
        taken < maximumInsideSteps()
    }
}

extension BipartiteMatching.Machine {
    mutating func step(_ action: Action) throws { try send(action) }
}

extension DependencyOrder.Machine {
    package mutating func step(_ action: Action) throws { try send(action) }
}

extension EffectDelivery.Machine {
    mutating func step(_ action: Action) throws { try send(action) }
}

extension ExplorationControl.Machine {
    mutating func step(_ action: Action) throws { try send(action) }
}

extension InitializationCertificate.Machine {
    package mutating func step(_ action: Action) throws { try send(action) }
}

extension PostOrderClosure.Machine {
    package mutating func step(_ action: Action) throws { try send(action) }
}

extension ShortestTraceSearch.Machine {
    package mutating func step(_ action: Action) throws { try send(action) }
}

extension SimulationControl.Machine {
    mutating func step(_ action: Action) throws { try send(action) }
}

extension StronglyConnectedComponents.Machine {
    package mutating func step(_ action: Action) throws { try send(action) }
}

extension SystemScheduling.Machine {
    mutating func step(_ action: Action) throws { try send(action) }
}

extension ValueNumbering.Machine {
    package mutating func step(_ action: Action) throws { try send(action) }
}

extension VisibleSymbols.Machine {
    package mutating func step(_ action: Action) throws { try send(action) }
}
