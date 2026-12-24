/// A model that runs on an actor of its own: a `@Linked` member, or the top model of a system with links.
///
/// The macro writes the conformance. Everything in it is static data from the gate, or a call of the author's own
/// method in place: no decision lives here. The decisions are `AdmissionRules.admitsBatch` (is there room for a step)
/// and `SystemScheduling`'s order and budget rules (which step next, and when a run stops).
public protocol _LinkedRunnable: Sendable {
    /// The messages the model takes: its actions as other models reach them, and, for a holder, each member's
    /// outputs on their way to its `@Outputs(of:)` method.
    associatedtype _LinkInput: Sendable
    /// The turns of the model's own process, in reading order (none for a model without one).
    associatedtype _LinkTurn: Sendable
    /// Everything one step emits on a link: a send to another model, or an output to its holder.
    associatedtype _LinkSend: Sendable

    /// Every turn, in reading order.
    static var _linkTurns: [_LinkTurn] { get }
    /// Whether the model's turns and deliveries are kept oldest first (`@Fair(.strong)`), not round robin. That keeps
    /// strong fairness only for a step whose enabledness is the actor's own. A step that waits for room in another
    /// model's mailbox can lose that room to another sender each time it frees, so across actors it is only weakly
    /// fair: it runs once the room stays free. The check must not count it as strongly fair.
    static var _linkStrong: Bool { get }
    /// The most messages a step can put on each of the model's links, from the gate's send sites. A step runs only
    /// once every link it can use has room for that many.
    static func _linkMost(_ turn: _LinkTurn) -> LinkSlots
    static func _linkMost(_ input: _LinkInput) -> LinkSlots
    /// The link a send leaves by, numbered as `LinkSlots` numbers them.
    static func _linkPort(_ send: _LinkSend) -> Int

    /// Takes `turn` in place. False: the turn can't run (the process is elsewhere, or `#when` refused before any
    /// write), and nothing was written. What the step emits is appended to `out`, in order.
    mutating func _linkTake(_ turn: _LinkTurn, into out: inout [_LinkSend]) -> Bool
    /// Takes `input` in place. False: `#when` refused it before any write.
    mutating func _linkTake(_ input: _LinkInput, into out: inout [_LinkSend]) -> Bool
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
