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

    /// The value's turns now, in reading order. They can differ from state to state (a holder of copies has the turns
    /// of the copies it holds), so whoever runs the model asks again after each step.
    func _turns<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E)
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

    /// What the step in progress emitted, oldest first. Empty between steps: whoever ran the step takes it out
    /// before the next one.
    var _said: [_Said] { get set }
    /// Takes `turn` in place. False: the turn can't run (the process is elsewhere, or `#when` refused before any
    /// write), and nothing was written, `_said` included.
    mutating func _take(_ turn: _Turn) -> Bool
    /// Takes `input` in place. False: `#when` refused it before any write, and nothing was written.
    mutating func _apply(_ input: _Input) -> Bool
    /// Whether the model takes an input only once none of its turns can run, as a holder of owned members does: its
    /// members run to idle between inputs (`SystemMachine.steps`). Whoever runs the model keeps to it, so `_apply`
    /// does not look: the composer explores no input while a turn of the model can run, and an actor runs a turn
    /// before it delivers.
    static var _inputsWaitForIdle: Bool { get }
}

extension _LinkedModel {
    /// A model takes its inputs between any of its turns unless it says otherwise.
    @inlinable public static var _inputsWaitForIdle: Bool { false }

    /// Gives the model `input` in place, as a holder that runs it delivers a message (`Driver`'s inbox): a refusal,
    /// with nothing written, when the model does not take it now.
    @inlinable public mutating func take(_ input: _Input) throws {
        guard _apply(input) else { throw Refused(reason: "The model does not take this input now") }
    }

    /// Whether the model takes `input` now, as `take(_:)` would: for a claim, such as that a holder's oldest message
    /// is one its model takes. The model is not changed.
    @inlinable public func accepts(_ input: _Input) -> Bool {
        var model = self
        return model._apply(input)
    }

    /// The turns of the model's own process now, for a holder that runs them itself (`Driver`): it picks one and
    /// passes it to `run(_:)`. A model a holder drives this way has no turns of its own in the holder.
    @inlinable public var turns: [_Turn] { _turnList }

    /// Runs `turn` in place, as a holder that drives the model's process does: a refusal, with nothing written, when
    /// the turn can't run now.
    @inlinable public mutating func run(_ turn: _Turn) throws {
        guard _take(turn) else { throw Refused(reason: "The model's turn can't run now") }
    }

    /// The value's turns now, in reading order, as a list.
    @inlinable public var _turnList: [_Turn] {
        var turns: [_Turn] = []
        _turns { turns.append($0) }
        return turns
    }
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
}
