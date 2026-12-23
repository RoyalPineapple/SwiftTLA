/// What a running model is to the one runtime: the author's struct, which takes its own steps in place.
///
/// The compiler generates every requirement on the model's `Machine` from the model's own declaration. A model with
/// `@Owned` members is the same kind of thing as one without: its turns include each member's turns, taken through the
/// member's property, whose accessor hands what the member said to the holder's `@Outputs(of:)` method in the same
/// step. What a step said waits in the struct's outbox (`_SaysOutputs`) until the runtime takes it.
///
/// Every requirement names runtime types only. The checker reaches a model through these same entries: it copies the
/// struct and calls `_heldTake` once for each choice a `#oneOf` can make (`forEachSuccessor`), so the machine it
/// checks is the machine that runs. A running app's `#oneOf` picks at random (`ChoicePicker`), set once for the run.
@_documentation(visibility: internal)
public protocol _HeldMachine {
    /// The author's struct.
    associatedtype HeldModel
    /// One input: an `@Action` with its arguments.
    associatedtype Action

    /// Every inside step the model can ever take, numbered from 1, in the order the runtime tries them.
    static var _heldTurns: [Int] { get }

    /// Takes inside step `turn` on `model` in place. False, with `model` unchanged, when the step is not enabled or a
    /// `#when` refuses.
    static func _heldTake(_ turn: Int, on model: inout HeldModel) -> Bool

    /// Takes `input` on `model` in place, as `_heldTake` takes a turn.
    static func _heldApply(_ input: Action, on model: inout HeldModel) -> Bool

    /// True when no inside step is enabled at any depth: the model is idle and may take an input.
    static func _heldIsQuiet(_ model: HeldModel) -> Bool
}
