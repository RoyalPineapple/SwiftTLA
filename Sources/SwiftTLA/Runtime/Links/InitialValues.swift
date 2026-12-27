/// A leaf has a compiled initializer and no children. Read the chosen value
/// with its control fields, after removing any arriving effects.
public extension SystemMemberModel where Machine: GeneratedModelMachine {
    @_documentation(visibility: internal)
    static var _hasLinkedMembers: Bool { false }

    @_documentation(visibility: internal)
    static func _initialValues(configuration: Machine.Configuration) throws -> [Self] {
        let outcomes = try Machine._starts(configuration: configuration, sampled: false)
        return try _completeNativeInitialOutcomes(outcomes).map { try $0._systemStep().member._systemModel() }
    }
}

/// A linked subtree cannot be started separately by the value that owns it.
/// Its enclosing root supplies its links and starts the whole network.
public extension SystemMemberModel where Machine: _ConfiguredStarts {
    @_documentation(visibility: internal)
    @_disfavoredOverload
    static func _initialValues(configuration _: Machine.Configuration) throws -> [Self] {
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
