/// The most events an operation can emit to its holder, before any addressed reply.
public struct StepPlan: Sendable {
    public let toHolder: Int

    public init(toHolder: Int) {
        precondition(toHolder >= 0)
        self.toHolder = toHolder
    }
}

/// A model receives one typed action and returns the reply for that action.
///
/// A generic caller uses `M.StepInput`, `M.StepReply` and `M.Output`. An action that returns
/// nothing has a reply case without a payload. A business denial is a reply.
/// A guard that declines the action throws `Refusal`.
///
/// `step` invokes the action on this value. The running root checks external
/// input domains at ingress. An owned call can supply any value of the input type.
public protocol Model: Sendable, _MemberSender, _SaysOutputs, _TurnScheduling where _Outputs.Output == Output {
    /// The authored actions and their arguments. Internal process turns have no input case.
    associatedtype StepInput: Sendable
    /// One case per action, even when two actions return the same Swift type.
    associatedtype StepReply: Sendable
    /// The model's `@Outputs` enum. A model without outputs emits no values.
    associatedtype Output: Sendable = Never

    /// The bound is selected by the request, without performing the operation.
    static func plan(of input: StepInput) -> StepPlan

    @_documentation(visibility: internal)
    @discardableResult
    mutating func step(_ input: StepInput, _swiftTLAChoices: ChoiceScript?,
                       _swiftTLAAssertions: _AuthoredAssertions?) throws(Refusal) -> StepReply
}

public extension Model {
    @discardableResult
    mutating func step(_ input: StepInput) throws(Refusal) -> StepReply {
        try step(input, _swiftTLAChoices: nil, _swiftTLAAssertions: nil)
    }

    // Authors can already have nested types named Input or Reply. A generic
    // caller sees the action and result types even when those names are taken.
    typealias Input = StepInput
    typealias Reply = StepReply
}

extension Model {
    /// The output declaration's case, independent of its associated values.
    package static func _swiftTLAOutputCase(_ output: Output) -> Int {
        _Outputs._caseIndex(output)
    }
}

/// Ordinary dispatch accepts any Sendable payload. Identity is available when
/// the actual fields admit a checked projection.
public extension Model where Self: _HeldFields {
    /// Every field and setting that distinguishes this state, including owned members.
    /// The author's equality and observation view can select different fields.
    var structuralIdentity: _HeldKey<Self> { _HeldKey(self) }
}

public extension Model where Output == Never {
    static func plan(of input: StepInput) -> StepPlan { .init(toHolder: 0) }
}

/// A silent model needs no field or queue to participate in ordinary owned calls.
@_documentation(visibility: internal)
public struct _SilentOutputs: _OutputBinding, Sendable {
    public var _said: [Never] {
        get { [] }
        set { _ = newValue }
    }
    public static func _caseIndex(_ output: Never) -> Int {}
    public static func _observation(_ output: Never) -> TransitionEffectObservation {}
}

public extension Model where Output == Never {
    @_documentation(visibility: internal)
    var _swiftTLAOutputs: _SilentOutputs {
        get { _SilentOutputs() }
        set { _ = newValue }
    }
}

/// A checked reply validates the reserved operation even when no observer
/// needs its value. A receiver with only void methods cannot answer a ticket.
@_documentation(visibility: internal)
public protocol _LinkedReply: Sendable {
    func _observation(matching requested: String?, recording: Bool) throws -> TransitionEffectObservation?
}

extension _LinkedReply {
    public func _observation(matching requested: String?, recording: Bool) throws -> TransitionEffectObservation? {
        if let requested { throw ModelCompositionError.wrongReply(expected: requested, actual: nil) }
        return nil
    }
}
