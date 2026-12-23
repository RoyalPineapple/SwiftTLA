/// What a running model is to the one runtime: a plain value that takes its own steps in place.
///
/// `@TLAModel` generates every requirement from the model's own declaration. A model with `@Owned` members is the
/// same kind of thing as one without: its turns include each member's turns, taken through the member's property, and
/// the property's accessor hands what the member said to the holder's `@Outputs(of:)` method in the same step. A
/// `@Linked` member is its own `HeldModel` on its own actor; `_sends` says how much room a step needs on each link.
///
/// Every requirement names runtime types only. The checker reaches a model through these same entries: it copies the
/// value and calls `_take` once for each choice a `#oneOf` can make (`forEachSuccessor`), so the machine it checks is
/// the machine that runs. A running app's `#oneOf` picks at random (`ChoicePicker`), set once for the whole run.
@_documentation(visibility: internal)
public protocol _HeldModel: Sendable {
    /// One inside step: a turn of the model's own process, or a turn of a held member, wrapped.
    associatedtype _Turn: Hashable & Sendable
    /// One input: an `@Action` with its arguments.
    associatedtype _Input: Hashable & Sendable

    /// Every turn the model can ever take, in the order the runtime tries them (round robin starts from it).
    static var _turns: [_Turn] { get }

    /// Takes `turn` in place. False, with the value unchanged, when the turn is not enabled or a `#when` refuses:
    /// every refusal comes before the turn's first write.
    mutating func _take(_ turn: _Turn) -> Bool

    /// Takes `input` in place, as `_take` takes a turn.
    mutating func _apply(_ input: _Input) -> Bool

    /// True when no turn is enabled at any depth: the model is idle and may take an input.
    var _isQuiet: Bool { get }
}
