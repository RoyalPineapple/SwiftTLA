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
    public mutating func step(_ action: Action) throws { try send(action) }
}

extension DependencyOrder.Machine {
    public mutating func step(_ action: Action) throws { try send(action) }
}

extension EffectDelivery.Machine {
    public mutating func step(_ action: Action) throws { try send(action) }
}

extension ExplorationControl.Machine {
    public mutating func step(_ action: Action) throws { try send(action) }
}

extension InitializationCertificate.Machine {
    public mutating func step(_ action: Action) throws { try send(action) }
}

extension PostOrderClosure.Machine {
    public mutating func step(_ action: Action) throws { try send(action) }
}

extension ShortestTraceSearch.Machine {
    public mutating func step(_ action: Action) throws { try send(action) }
}

extension SimulationControl.Machine {
    public mutating func step(_ action: Action) throws { try send(action) }
}

extension StronglyConnectedComponents.Machine {
    public mutating func step(_ action: Action) throws { try send(action) }
}

extension SystemScheduling.Machine {
    public mutating func step(_ action: Action) throws { try send(action) }
}

extension ValueNumbering.Machine {
    public mutating func step(_ action: Action) throws { try send(action) }
}

extension VisibleSymbols.Machine {
    public mutating func step(_ action: Action) throws { try send(action) }
}
