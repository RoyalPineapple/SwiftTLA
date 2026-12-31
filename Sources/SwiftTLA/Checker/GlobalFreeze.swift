/// Select a breadth-first search in which each dictionary stops changing on the
/// layer where *any* branch first contains the requested value. This restricts
/// the explored edges. It never adds a move to the generated machine.
public struct FreezeOnFirstHit<State>: Sendable {
    public let policy: GlobalFreeze

    public init(_ fields: [KeyPath<State, [String: Int]>], whenContaining goal: Int) throws where State: GeneratedModelFields {
        try self.init(selecting: fields, whenContaining: goal)
    }

    /// The same selection over fields that are total maps, whatever their keys.
    public init<Key: Hashable>(_ fields: [KeyPath<State, TotalMap<Key, Int>>], whenContaining goal: Int) throws
    where State: GeneratedModelFields {
        try self.init(selecting: fields, whenContaining: goal)
    }

    private init(selecting fields: [PartialKeyPath<State>], whenContaining goal: Int) throws where State: GeneratedModelFields {
        guard !fields.isEmpty else { throw ExplorationError.emptyFreezeSelection }
        let identities = State.fieldIdentities
        var seen = Set<GeneratedModelFieldIdentity>()
        let selected = try fields.enumerated().map { index, field in
            guard let identity = identities[field] else { throw ExplorationError.undeclaredFreezeField(index: index) }
            guard seen.insert(identity).inserted else { throw ExplorationError.duplicateFreezeField(identity.sourceName) }
            return identity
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
    private var hitLevels: [Int]

    package init(_ policy: GlobalFreeze) throws {
        self.policy = policy
        hitLevels = Array(repeating: 0, count: policy.fields.count)
        tokens = try policy.fields.map {
            guard let token = TLAStateProjection.Token(validating: $0.formalName) else {
                throw TLAStateProjectionDiagnostic.invalidKey(path: $0.formalName)
            }
            return token
        }
    }

    package mutating func permits<Machine: StateMachine>(
        from source: Machine, to target: Machine, successorLevel: Int
    ) throws -> Bool {
        let fields = try observedFields(from: source, to: target, successorLevel: successorLevel, hits: hitLevels)
        guard FreezeRules.permits(firstHits: hitLevels, changed: fields.changed, level: successorLevel) else { return false }
        hitLevels = FreezeRules.recordedHits(firstHits: hitLevels, containsGoal: fields.containsGoal, level: successorLevel)
        return true
    }

    /// The Checker owns hit levels during checking. Replay retains them while waiting for the next row.
    /// Read only fields whose changes or first hits can still affect admission.
    func observedFields<Machine: StateMachine>(
        from source: Machine, to target: Machine, successorLevel: Int, hits hitLevels: [Int]
    ) throws -> (changed: [Bool], containsGoal: [Bool]) {
        let after = try target.formalProjection(of: target.snapshot)
        var before: TLAStateProjection?
        var changed = Array(repeating: false, count: tokens.count)
        for index in tokens.indices where FreezeRules.frozenBefore(hit: hitLevels[index], level: successorLevel) {
            if before == nil { before = try source.formalProjection(of: source.snapshot) }
            changed[index] = before?.value(for: tokens[index]) != after.value(for: tokens[index])
        }
        var containsGoal = Array(repeating: false, count: tokens.count)
        guard !changed.contains(true) else { return (changed, containsGoal) }
        for index in tokens.indices where FreezeRules.needsGoalObservation(hit: hitLevels[index]) {
            guard case .function(let values) = after.value(for: tokens[index]) else {
                throw TLAStateProjectionDiagnostic.invalidValue(path: policy.fields[index].formalName)
            }
            containsGoal[index] = values.values.contains(.int(policy.goal))
        }
        return (changed, containsGoal)
    }
}
