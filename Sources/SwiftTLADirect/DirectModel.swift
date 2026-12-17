/// A state machine whose transitions are its own compiled methods.
///
/// The model is a value. A check copies it, calls `step` on the copy and keeps the copy when `step` returns.
/// Nothing here is generated from the method bodies: `step` only names the actions and draws their parameters.
public protocol DirectModel: Hashable, Sendable {
    /// The actions in declaration order.
    static var actions: [DirectAction] { get }

    /// The properties that hold in every reachable state.
    static var invariants: [DirectInvariant<Self>] { get }

    /// Runs the action at `index` of `actions` on this value: draws each parameter with `oneOf`, then calls the
    /// authored method. Returns the action as an author would write it, for example `.begin(buyer: 1)`.
    mutating func step(_ index: Int) throws -> String
}

/// One action of a model.
public struct DirectAction: Equatable, Sendable {
    public let name: String
    /// How many leading choices of a run are the action's parameters. Later choices belong to its body.
    public let parameterCount: Int

    public init(_ name: String, parameterCount: Int = 0) {
        self.name = name
        self.parameterCount = parameterCount
    }
}

/// A named property of one state.
public struct DirectInvariant<Model: DirectModel>: Sendable {
    public let name: String
    public let holds: @Sendable (Model) -> Bool

    public init(_ name: String, _ holds: @escaping @Sendable (Model) -> Bool) {
        self.name = name
        self.holds = holds
    }
}
