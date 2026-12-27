/// A model receives one typed action and returns the reply for that action.
///
/// A generic caller uses `M.Input`, `M.Reply` and `M.Output`. An action that returns
/// nothing has a reply case without a payload. A business denial is a reply.
/// A guard that declines the action throws `Refusal`.
///
/// `step` invokes the action on this value. The running root checks external
/// input domains at ingress. An owned call can supply any value of the input type.
public protocol Model: Sendable, _HeldFields where HeldModel == Self {
    /// The authored actions and their arguments. Internal process turns have no input case.
    associatedtype StepInput: Sendable
    /// One case per action, even when two actions return the same Swift type.
    associatedtype StepReply: Sendable
    /// The model's `@Outputs` enum. A model without outputs emits no values.
    associatedtype Output: Sendable = Never

    @discardableResult
    mutating func step(_ input: StepInput) throws(Refusal) -> StepReply
}

public extension Model {
    // Authors can already have nested types named Input or Reply. A generic
    // caller sees the action and result types even when those names are taken.
    typealias Input = StepInput
    typealias Reply = StepReply

    /// Every field and setting that distinguishes this state, including owned members.
    /// The author's equality and observation view can select different fields.
    var structuralIdentity: _HeldKey<Self> { _HeldKey(self) }
}
