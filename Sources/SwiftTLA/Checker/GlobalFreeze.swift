/// Select a breadth-first search in which each dictionary stops changing on the
/// layer where *any* branch first contains the requested value. This restricts
/// the explored edges. It never adds a move to the generated machine.
public struct FreezeOnFirstHit<State>: Sendable {
    public let policy: GlobalFreeze

    public init(_ fields: [KeyPath<State, [String: Int]>], whenContaining goal: Int) throws where State: GeneratedModelFields {
        try self.init(selecting: fields, whenContaining: goal)
    }

    /// The same selection over fields that are total maps.
    public init(_ fields: [KeyPath<State, TotalMap<String, Int>>], whenContaining goal: Int) throws
    where State: GeneratedModelFields {
        try self.init(selecting: fields, whenContaining: goal)
    }

    private init(selecting fields: [PartialKeyPath<State>], whenContaining goal: Int) throws where State: GeneratedModelFields {
        let identities = State.fieldIdentities
        let selected = try fields.map { field in
            guard let identity = identities[field] else { throw ExplorationError.configurationMismatch }
            return identity
        }
        guard !selected.isEmpty, Set(selected).count == selected.count else {
            throw ExplorationError.configurationMismatch
        }
        policy = GlobalFreeze(fields: selected, goal: goal)
    }
}

/// Resolved check selection shared by native exploration, replay and formal export.
public struct GlobalFreeze: Sendable, Equatable {
    public let fields: [GeneratedModelFieldIdentity]
    public let goal: Int
}

/// One traversal owns the discovery levels. Replay rebuilds them from the whole
/// BFS prefix, including discoveries outside the counterexample.
package struct FreezeTraversal {
    private let policy: GlobalFreeze
    private let tokens: [TLAStateProjection.Token]
    private let observations: CheckingContextObservations?
    private var hitLevels: [Int]
    package var firstHit: [Int?] { hitLevels.map { $0 == 0 ? nil : $0 } }

    package init(_ policy: GlobalFreeze, observations: CheckingContextObservations? = nil) throws {
        self.policy = policy
        self.observations = observations
        hitLevels = Array(repeating: 0, count: policy.fields.count)
        tokens = try policy.fields.map {
            guard let token = TLAStateProjection.Token(validating: $0.formalName) else {
                throw ExplorationError.configurationMismatch
            }
            return token
        }
    }

    package mutating func permits<Machine: StateMachine>(
        from source: Machine, to target: Machine, successorLevel: Int
    ) throws -> Bool {
        observations?.recordLevelRead()
        let after = try target.formalProjection(of: target.snapshot)
        var before: TLAStateProjection?
        var changed = Array(repeating: false, count: tokens.count)
        for index in tokens.indices where GlobalFreezePolicy.frozenBefore(hit: hitLevels[index], level: successorLevel) {
            if before == nil { before = try source.formalProjection(of: source.snapshot) }
            changed[index] = before?.value(for: tokens[index]) != after.value(for: tokens[index])
        }
        guard GlobalFreezePolicy.permits(firstHits: hitLevels, changed: changed, level: successorLevel) else { return false }
        var containsGoal = Array(repeating: false, count: tokens.count)
        for index in tokens.indices where GlobalFreezePolicy.needsGoalObservation(hit: hitLevels[index]) {
            guard case .function(let values) = after.value(for: tokens[index]) else {
                throw ExplorationError.configurationMismatch
            }
            containsGoal[index] = values.values.contains(.int(policy.goal))
        }
        hitLevels = GlobalFreezePolicy.recordedHits(firstHits: hitLevels, containsGoal: containsGoal, level: successorLevel)
        return true
    }
}
