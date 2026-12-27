/// A model in a system of linked models: a `@Linked` member, or the model that holds them. The running system
/// (`LinkedActor`) and the checker (`LinkedComposition`) drive it through this one protocol, and both run the same
/// methods: each step is the author's own code, taken in place on the model's value. Only the checker copies a value
/// before a step.
///
/// The macro writes the conformance. Everything in it is static data from the gate, or a call of the author's own
/// method in place: no decision lives here. The decisions are `AdmissionRules.admitsBatch` (is there room for a step)
/// and `SystemScheduling`'s order and budget rules (which step next, and when a run stops).
///
/// What a step emits leaves it through one slot, `_said`, in the order the step emitted it: the model's outputs (to
/// its holder), its sends on links (`$member.send`, a requirement's `$role.send`), its awaited requests, and its
/// answers to awaited requests. `_port` names the link each one leaves by. The holder's wiring decides which mailbox a
/// link leads to and what message the receiver takes; the model never knows.
public protocol _LinkedModel: Sendable {
    // The associated types start with `_`, so an author's own nested `Input`, `Turn` or `Said` never clashes with them
    // once the macro adds the conformance.

    /// The messages the model takes: its actions as other models send them (an awaited action carries its caller),
    /// and, for a holder, each member's outputs and the answers to its own awaited requests.
    associatedtype _Input: Sendable
    /// One turn of the model's own process, one per synchronous region (none for a model without a process); for a
    /// holder of copies, one per copy as well. Round robin finds the turn that ran last by its value.
    associatedtype _Turn: Equatable & Sendable
    /// One thing a step emits: an output, a send on a link, an awaited request, or an answer to one.
    associatedtype _Said: Sendable

    /// The model's turns when it has the same turns in every state, as its holder numbers them; nil otherwise.
    static var _fixedTurns: [_Turn]? { get }
    /// The value's turns now, in reading order. They can differ from state to state (a holder of copies has the turns
    /// of the copies it holds), so whoever runs the model asks again after each step.
    func _turns<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E)
    /// The width includes an empty family site. All its bindings share its position.
    func _turnSites<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E) -> Int
    /// False when a descendant needs an extra program counter or a procedure
    /// frame that only its machine carries. Decide this before accepting an input.
    static var _holdsTurnState: Bool { get }
    /// Whether the model's turns and deliveries are kept oldest first (`@Fair(.strong)`), not round robin. That keeps
    /// strong fairness only for a step whose enabledness is the actor's own. A step that waits for room in another
    /// model's mailbox can lose that room to another sender each time it frees, so across actors it is only weakly
    /// fair: it runs once the room stays free. The check must not count it as strongly fair.
    static var _strong: Bool { get }
    /// The most a step can emit on each of the model's links, from the gate's send sites (`Stmt.mostMessages`). A
    /// step runs only once every link it can use has room for that many.
    static func _sends(_ turn: _Turn) -> LinkSlots
    static func _sends(_ input: _Input) -> LinkSlots
    /// The link `said` leaves by, numbered as `LinkSlots` numbers them.
    static func _port(_ said: _Said) -> Int
    /// The most one call of the action written `name` says to the model's holder, when the holder calls it in place
    /// on its owned member; nil when not known, which bounds nothing (`_ownedSaid`).
    static func _mostSaid(byAction name: String) -> Int?

    /// What the step in progress emitted, oldest first. Empty between steps: whoever ran the step takes it out
    /// before the next one.
    var _said: [_Said] { get set }
    /// Takes `turn` in place. False: the turn can't run (the process is elsewhere, or `#when` refused before any
    /// write), and nothing was written, `_said` included.
    mutating func _take(_ turn: _Turn) -> Bool
    /// Checking retains a legal silent self-loop as an outcome of its binding.
    mutating func _take(_ turn: _Turn, includeStutters: Bool) throws -> Bool
    /// Takes `input` in place. False: `#when` refused it before any write, and nothing was written.
    mutating func _apply(_ input: _Input) -> Bool
    /// The actor has checked the domain on this same state before entering the run.
    mutating func _apply(_ input: _Input, admitted: Bool) -> Bool
    /// Whether a silent turn left every stored field, including nested members, unchanged.
    func _sameTurnState(as other: Self) -> Bool
    /// Whether the model takes no action while `turn` can run, as a holder of owned members does for its members'
    /// turns: they run to idle between its actions, as the export's quiet rule says. Its own process's turns hold
    /// nothing back, and neither does a turn of a model without owned members. Whoever runs the model keeps to it, so
    /// `_apply` does not look: the composer explores no action while such a turn can run, and an actor runs such a
    /// turn before it delivers a request.
    static func _holdsActions(_ turn: _Turn) -> Bool
    /// Only an incoming action can be held by a busy owned member. Replies and outputs can still arrive.
    static func _isRequest(_ input: _Input) -> Bool
    /// Takes `input` in place as a request a caller awaits: the answer, or nil when `#when` refused it before any
    /// write, and nothing was written. The answer goes back to the caller through the model's outbox, which counts it
    /// as one more message on port 0.
    mutating func _answer(_ input: _Input) -> TransitionEffectObservation?
}

extension _LinkedModel {
    /// A model whose turns are not one fixed list.
    @_documentation(visibility: internal)
    public static var _fixedTurns: [_Turn]? { nil }

    @inlinable public static var _holdsTurnState: Bool { true }

    /// Linked-only and hand-written conformances have no separate outcome filter.
    public mutating func _take(_ turn: _Turn, includeStutters _: Bool) -> Bool { _take(turn) }

    public mutating func _apply(_ input: _Input, admitted: Bool) -> Bool { _apply(input) }

    /// A model takes its actions between any of its turns unless it says otherwise.
    @inlinable public static func _holdsActions(_ turn: _Turn) -> Bool { false }

    /// Models without linked members have no returning messages.
    @inlinable public static func _isRequest(_ input: _Input) -> Bool { true }

    // swiftlint:disable unavailable_function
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

    /// A model whose actions return nothing is never awaited: the gate refuses `await` on such an action.
    public mutating func _answer(_: _Input) -> TransitionEffectObservation? {
        preconditionFailure("Only an action that returns a value is awaited.")
    }
    // swiftlint:enable unavailable_function

    /// A model whose macro counts nothing for its actions.
    @inlinable public static func _mostSaid(byAction _: String) -> Int? { nil }

    /// The value's turns now, in reading order, as a list.
    @inlinable public var _turnList: [_Turn] {
        var turns: [_Turn] = []
        _turns { turns.append($0) }
        return turns
    }
}

extension _LinkedModel {
    /// A model without a field walk cannot establish that an enabled turn stutters.
    public func _sameTurnState(as _: Self) -> Bool { false }
}

extension _LinkedModel where Self: _HeldFields, HeldModel == Self {
    public func _sameTurnState(as other: Self) -> Bool { _HeldKey<Self>(self) == _HeldKey<Self>(other) }
}

/// For each link of a model, the most messages one step puts there. The macro writes one `static let` per step
/// kind, so a step reads a table and allocates nothing.
public struct LinkSlots: Sendable, Equatable {
    /// One count per link; empty when the step sends nothing.
    @usableFromInline let counts: [Int]

    @inlinable public init(_ counts: [Int]) { self.counts = counts.allSatisfy { $0 == 0 } ? [] : counts }

    /// A step that sends nothing.
    @inlinable public static var none: LinkSlots { LinkSlots([]) }

    @inlinable public var sendsNothing: Bool { counts.isEmpty }

    /// The most the step puts on `link`.
    @inlinable public subscript(_ link: Int) -> Int { link < counts.count ? counts[link] : 0 }

    /// The count the macro writes for a link when owned members' outputs answer each other through a chain it can't
    /// count (`LinkedSendCount.Count.unbounded`). No mailbox has room for it, so a step with it stops the run by name.
    public static let uncountable = Int(Int32.max)

    /// Whether every link's count is a real one. A holder's count can be a multiple of a member's uncountable one.
    @inlinable public var counted: Bool { counts.allSatisfy { $0 < Self.uncountable } }
}
