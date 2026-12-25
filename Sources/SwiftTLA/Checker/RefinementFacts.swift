/// What each refinement claim says about the states and moves the composed Checker explored, for its temporal check
/// to judge: which initial states map to a start of the abstract model, which moves map to an abstract step or leave
/// the image unchanged, and for each fairness promise of the abstract model, which moves keep it and where its action
/// is enabled. The model hands over each claim's abstract model and mapping; nothing here decides whether it holds.
package final class RefinementFacts<Machine: StateMachine>: _RefinementVisitor {
    package struct Claim {
        /// For each state: false only for an initial state whose image is not an abstract start.
        package var starts: [Bool]
        /// For each move.
        package var steps: [Bool]
        package var promises: [(strong: Bool, takes: [Bool], enabled: [Bool])]
    }

    private let states: [Machine.Snapshot]
    private let initial: Set<Int>
    private let moves: [(source: Int, target: Int)]
    /// Each claim visited: its facts, or why they can't be had (the abstract model's configuration or assumptions).
    package private(set) var claims: [Machine.Property: Result<Claim, any Error>] = [:]

    /// `states` in number order; `initial` and `moves` by position in `states`, from zero.
    package init(states: [Machine.Snapshot], initial: [Int], moves: [(source: Int, target: Int)]) {
        self.states = states
        self.initial = Set(initial)
        self.moves = moves
    }

    package func visit<Abstract: StateMachine>(_ property: Machine.Property, initialMachines: [Abstract],
                                               abstractBehavior: ModelBehavior,
                                               mapping: (Machine.Snapshot) throws -> Abstract) throws {
        claims[property] = Result {
            try facts(initialMachines: initialMachines, abstractBehavior: abstractBehavior, mapping: mapping)
        }
    }

    private func facts<Abstract: StateMachine>(initialMachines: [Abstract], abstractBehavior: ModelBehavior,
                                               mapping: (Machine.Snapshot) throws -> Abstract) throws -> Claim {
        guard let first = initialMachines.first else { throw ExplorationError.noInitialStates }
        for machine in initialMachines {
            guard machine.hasSameConfiguration(as: first) else { throw ExplorationError.configurationMismatch }
            guard try machine.assumptionsHold() else { throw ExplorationError.assumptionViolated }
        }
        let fairness = abstractBehavior == .specification ? try first.fairnessConditions() : []
        let starts = Set(initialMachines.map(\.snapshot))
        let images = try states.map { state in
            let image = try mapping(state)
            guard image.hasSameConfiguration(as: first) else { throw ExplorationError.configurationMismatch }
            return image
        }
        var known: [Abstract.Snapshot: [Abstract.Snapshot: Set<Abstract.Action>]] = [:]
        func successors(_ image: Abstract) throws -> [Abstract.Snapshot: Set<Abstract.Action>] {
            if let found = known[image.snapshot] { return found }
            let found = try image.successors().reduce(into: [Abstract.Snapshot: Set<Abstract.Action>]()) {
                $0[$1.machine.snapshot, default: []].insert($1.action)
            }
            known[image.snapshot] = found
            return found
        }
        func takes(_ condition: MachineFairnessCondition<Abstract.Snapshot, Abstract.Action>, from source: Abstract.Snapshot,
                   to target: Abstract.Snapshot, by actions: Set<Abstract.Action>) throws -> Bool {
            try actions.contains(where: condition.matches) && (condition.changes?(source, target) ?? (source != target))
        }
        let steps = try moves.map { move in
            let (source, target) = (images[move.source].snapshot, images[move.target].snapshot)
            return try source == target || successors(images[move.source])[target] != nil
        }
        let promises = try fairness.map { condition in
            (strong: condition.isStrong,
             takes: try moves.map { move in
                 let (source, target) = (images[move.source].snapshot, images[move.target].snapshot)
                 return try successors(images[move.source])[target].map {
                     try takes(condition, from: source, to: target, by: $0)
                 } ?? false
             },
             enabled: try images.map { image in
                 try successors(image).contains { target, actions in
                     try takes(condition, from: image.snapshot, to: target, by: actions)
                 }
             })
        }
        return Claim(starts: states.indices.map { !initial.contains($0) || starts.contains(images[$0].snapshot) },
                     steps: steps, promises: promises)
    }
}
