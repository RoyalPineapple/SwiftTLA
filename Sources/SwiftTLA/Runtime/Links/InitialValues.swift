/// A leaf has a compiled initializer and no children. Read the chosen value
/// with its control fields, after removing any arriving effects.
public extension SystemMemberModel where Machine: GeneratedModelMachine {
    @_documentation(visibility: internal)
    static var _hasLinkedMembers: Bool { false }

    @_documentation(visibility: internal)
    static func _initialValues(configuration: Machine.Configuration, checking: inout _FixedConfiguration?) throws -> [Self] {
        let alternatives = try Machine._starts(configuration: configuration, sampled: false)
        try checking?.checkLeaf(alternatives)
        return try alternatives.map { try $0._systemStep().member._systemModel() }
    }
}

/// A linked subtree cannot be started separately by the value that owns it.
/// Its enclosing root supplies its links and starts the whole network.
public extension SystemMemberModel where Machine: _ConfiguredStarts {
    @_documentation(visibility: internal)
    @_disfavoredOverload
    static func _initialValues(configuration _: Machine.Configuration, checking _: inout _FixedConfiguration?) throws -> [Self] {
        throw SystemMachineError.unresolvedLink(String(describing: Self.self))
    }
}

/// Keep each member's alternatives typed. The shared choice order supplies
/// only the indices, so a holder never erases a child or replays its initializer.
@_documentation(visibility: internal)
public func _initialProduct<Value>(_ sizes: [Int], _ build: ([Int]) -> Value) -> [Value] {
    var values: [Value] = []
    ChoiceEnumeration.forEachCombination(sizes: sizes) { indices in
        values.append(_buildAuthoredModel { build(indices) })
    }
    return values
}

extension SystemMemberModel {
    /// A copy without process families already carries its start in its stored properties.
    @_documentation(visibility: internal)
    public mutating func _swiftTLAStartCopy() {}

    @_documentation(visibility: internal)
    public static func _swiftTLAStartCopies(_: inout [MemberID<Self>: Self]) {}
}

/// Evidence carried by the checker's startup product. A missing receiver
/// is deferred so an empty child cannot hide a disjoint false binding.
/// A live start passes nil. No evidence is stored in the application or graph.
@_documentation(visibility: internal)
public struct _FixedConfiguration: Sendable {
    var unavailable: SystemMachineError?

    private mutating func check<Value>(first: Value?, model: String, assumption: String,
                                       holds: (Value) throws -> Bool) throws {
        guard let first else {
            if unavailable == nil { unavailable = .noAssumptionReceiver(model: model, name: assumption) }
            return
        }
        guard try holds(first) else { throw ExplorationError.assumptionViolated }
    }

    mutating func checkLeaf<Machine: SystemMemberMachine>(_ starts: [Machine]) throws {
        try checkLeaf(starts.first, name: Machine._firstFixedAssumption)
    }

    /// The standalone checker has no enclosing product to finish admission.
    /// A fixed declaration shares one binding across all initial choices.
    static func checkStart<Machine: StateMachine>(_ start: Machine, first: Bool) throws {
        if let name = (Machine.self as? any SystemMemberMachine.Type)?._firstFixedAssumption {
            guard first else { return }
            var checking = Self()
            try checking.checkLeaf(start, name: name)
        } else {
            // Without a fixed declaration, retain the per-start protocol predicate.
            guard try start.assumptionsHold() else { throw ExplorationError.assumptionViolated }
        }
    }

    static func checkEmptyLeaf<Machine: StateMachine>(_ starts: [Machine]) throws {
        guard starts.isEmpty, let leaf = Machine.self as? any SystemMemberMachine.Type else { return }
        var checking = Self()
        try checking.checkLeaf(starts.first, name: leaf._firstFixedAssumption)
        if let error = checking.unavailable { throw error }
    }

    static func firstStart<Machine: StateMachine>(_ starts: [Machine]) throws -> Machine {
        guard let first = starts.first else {
            try checkEmptyLeaf(starts)
            throw ExplorationError.noInitialStates
        }
        return first
    }

    private mutating func checkLeaf<Machine: StateMachine>(_ first: Machine?, name: String?) throws {
        guard let name else { return }
        try check(first: first, model: Machine._modelDeclarationName, assumption: name) {
            try $0.assumptionsHold()
        }
    }

    /// The getter can only read constants and settings. Take one real value
    /// from this declaration's alternatives, not one per enclosing combination.
    public mutating func checkHolder<Spec: SystemSpecification, Value>(
        _ owner: Spec.Type, starts: [Value], loading: (Value) throws -> Spec.Model
    ) throws {
        let checks = owner._assumptions
        guard let name = checks.first?.name else { return }
        try check(first: starts.first, model: owner.name, assumption: name) { first in
            let model = try loading(first)
            return checks.allSatisfy { $0.holds(model) }
        }
    }
}
