/// One step a running system of linked models took, as an observer of the system hears it.
///
/// The steps of one system are numbered by `sequence`, 1, 2, 3, ..., with no gaps, and in that order they are a path
/// the check could have taken: each step's number orders it against every step whose effect it could see or change.
///
/// - A step that sends holds `LinkSystem.publishing` from its room check to the end of its publishing, and takes its
///   number while holding it, after its room check and before its first write. So the sending steps are numbered in
///   the order they took effect, as the lock orders them.
/// - A delivery that sends nothing holds no lock but its mailbox's. Its only effect another actor can see is the
///   removal of its message, and it takes its number in the same hold of the mailbox's lock as that removal. A sending
///   step that read the mailbox (for room) before the removal took its number before too, and one that writes to it
///   after took its number after; a step that used the room it freed checked for it after the removal, so it took its
///   number after. A sending step that read the mailbox while the message was still there and is numbered after the
///   removal only saw one message more, and the room rule never admits less with fewer queued, so the path holds.
/// - A turn that sends nothing changes only its own model, so any number taken while it runs orders it.
///
/// The observer is called for a step that sends while the step holds the publishing lock, and for one that sends
/// nothing right after it took effect, holding no lock. So calls can come from several actors at once and out of
/// order: order them by `sequence`.
public struct LinkObservedStep: Sendable {
    /// Which of the actor's steps ran.
    public enum Step: Sendable {
        /// The model's turn `index` (from 0, in the order the model's value listed its turns before the step), `turn`.
        case turn(index: Int, turn: any Sendable)
        /// The delivery of `message`, the front of `mailbox` (`LinkChannel.id`), as the model's input.
        case delivery(mailbox: ObjectIdentifier, message: any Sendable)
    }

    /// What one step put on one mailbox, oldest first, as the mailbox holds them.
    public struct Put: Sendable {
        public let mailbox: ObjectIdentifier
        public let messages: [any Sendable]

        @usableFromInline init(mailbox: ObjectIdentifier, messages: [any Sendable]) {
            self.mailbox = mailbox
            self.messages = messages
        }
    }

    /// The step's place in the system's order, from 1.
    public let sequence: Int
    /// The name the step's actor was made with.
    public let actor: String
    public let step: Step
    /// The messages the step put, per mailbox, in the order the step first put on each.
    public let puts: [Put]

    @usableFromInline init(sequence: Int, actor: String, step: Step,
                           puts: [(mailbox: ObjectIdentifier, messages: [any Sendable])]) {
        self.sequence = sequence
        self.actor = actor
        self.step = step
        self.puts = puts.map { Put(mailbox: $0.mailbox, messages: $0.messages) }
    }
}

/// Hears each step of a running system (`LinkObservedStep`): it only listens, must not call back into the system, and
/// should be quick, since a step that sends calls it while holding the system's publishing lock. Calls come from
/// several actors at once, and not in `sequence` order.
public typealias LinkObserver = @Sendable (LinkObservedStep) -> Void

/// Whether a pass reports its steps: a type, so each pass is compiled for one answer, and a step of an unobserved
/// system carries no test for the observer.
@usableFromInline protocol LinkObserving { static var observed: Bool { get } }
@usableFromInline enum LinkUnobserved: LinkObserving { @inlinable static var observed: Bool { false } }
@usableFromInline enum LinkObserved: LinkObserving { @inlinable static var observed: Bool { true } }
