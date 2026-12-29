/// A model's bound inputs, internal turns and ordered emissions. The
/// generated subject owns the value in both checking and execution.
public protocol _LinkedModel: Sendable, _TurnScheduling {
    /// Connect synchronous services on the running value. Passing nil restores
    /// its checked answers before a snapshot leaves the run.
    static var _bindServices: (@Sendable (inout Self, ServiceCalls?) throws -> Void)? { get }

    // The associated types start with `_`, so an author's own nested `Input`, `Turn` or `Said` never clashes with them
    // once the macro adds the conformance.

    /// One external input. The network owns the messages on physical wires.
    associatedtype _Input: Sendable
    /// One turn of the model's own process, one per synchronous region (none for a model without a process); for a
    /// holder of copies, one per copy as well. Round robin finds the turn that ran last by its value.
    associatedtype _Turn: Equatable & Sendable
    /// One authored output. Sends and addressed replies travel on their typed queues.
    associatedtype _Said: Sendable

    /// The model's turns when it has the same turns in every state, as its holder numbers them; nil otherwise.
    static var _fixedTurns: [_Turn]? { get }
    /// The value's turns now, in reading order. They can differ from state to state (a holder of copies has the turns
    /// of the copies it holds), so whoever runs the model asks again after each step.
    func _turns<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E)
    /// The width includes an empty family site. All its bindings share its position.
    func _turnSites<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E) -> Int
    /// Admission checks each destination against its bound demand before running the operation.
    static func _sends(_ turn: _Turn) -> LinkSlots
    static func _sends(_ input: _Input) -> LinkSlots
    /// What the step in progress emitted, oldest first. Empty between steps: whoever ran the step takes it out
    /// before the next one.
    var _said: [_Said] { get set }
    /// One dispatch for checking and application turns. Checking includes legal
    /// silent occurrences. Only the running root receives a gateway capability.
    mutating func _take(_ turn: _Turn, includeStutters: Bool, services: ServiceCalls?) throws -> Bool
    /// The actor has checked the domain on this same state before entering the run.
    mutating func _apply(_ input: _Input, admitted: Bool) -> Bool
    /// Whether a silent turn left every stored field, including nested members, unchanged.
    func _sameTurnState(as other: Self) -> Bool
    /// A holding turn defers inputs and queued requests while it can change the owned state.
    static func _holdsActions(_ turn: _Turn) -> Bool
}

extension _LinkedModel {
    /// A model whose turns are not one fixed list.
    @_documentation(visibility: internal)
    public static var _fixedTurns: [_Turn]? { nil }

    public mutating func _take(_ turn: _Turn) -> Bool {
        _stepInPlace { try _take(turn, includeStutters: false, services: nil) } == true
    }

    public mutating func _take(_ turn: _Turn, includeStutters: Bool) throws -> Bool {
        try _take(turn, includeStutters: includeStutters, services: nil)
    }

    public mutating func _apply(_ input: _Input) -> Bool { _apply(input, admitted: false) }

    /// A model takes its actions between any of its turns unless it says otherwise.
    @inlinable public static func _holdsActions(_ turn: _Turn) -> Bool { false }

    /// The standalone roster keeps each member separate. Owned holders supply
    /// their site width as part of the same walk that binds their turns.
    @inlinable public func _turnSites<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E) -> Int {
        var count = 0
        try _turns { (turn: _Turn) throws(E) in
            try visit(turn)
            count += 1
        }
        return count
    }

    /// The value's turns now, in reading order, as a list.
    @inlinable public var _turnList: [_Turn] {
        var turns: [_Turn] = []
        _turns { turns.append($0) }
        return turns
    }
}

extension _LinkedModel where Self: _HeldFields {
    public func _sameTurnState(as other: Self) -> Bool { _HeldKey<Self>(self) == _HeldKey<Self>(other) }
}

/// For each link of a model, the most messages one step puts there. The macro writes one `static let` per step
/// kind, so a step reads a table and allocates nothing.
public struct LinkSlots: Sendable, Equatable {
    /// One count per link; empty when the step sends nothing.
    @usableFromInline let counts: [Int]

    /// A concrete path through scalar owned members to a nested inbox.
    @_documentation(visibility: internal)
    public struct Nested: Sendable, Equatable {
        let path: [Int]
        let count: Int

        public init(_ path: [Int], _ count: Int) {
            self.path = path
            self.count = count
        }
    }

    @usableFromInline let nested: [Nested]

    @inlinable public init(_ counts: [Int], nested: [Nested] = []) {
        self.counts = counts.allSatisfy { $0 == 0 } ? [] : counts
        self.nested = nested
    }

    /// A step that sends nothing.
    @inlinable public static var none: LinkSlots { LinkSlots([]) }

    @inlinable public var sendsNothing: Bool { counts.isEmpty && nested.isEmpty }

    /// The most the step puts on `link`.
    @inlinable public subscript(_ link: Int) -> Int { link < counts.count ? counts[link] : 0 }

    /// A step with an unknown bound cannot reserve room in a mailbox.
    public static let uncountable = Int(Int32.max)

    /// Whether every link's count is a real one. A holder's count can be a multiple of a member's uncountable one.
    public var counted: Bool {
        counts.allSatisfy { $0 >= 0 && $0 < Self.uncountable }
            && nested.allSatisfy { $0.path.count >= 2 && $0.count > 0 && $0.count < Self.uncountable }
    }
}
