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

/// The runtime's side of a model that runs on its own struct: loading the struct from the machine and storing it back,
/// and taking what each step said.
@_documentation(visibility: internal)
public protocol _HeldRunning: _HeldMachine, LiveMachine {
    /// The author's struct at the machine's state.
    func _heldLoaded() throws -> HeldModel
    /// The machine at the state `model` holds.
    static func _heldMachine(_ model: HeldModel) -> Self
    /// What `model` said since it was last asked, in order, leaving its outbox empty.
    static func _heldTakeOutputs(_ model: inout HeldModel) -> [Output]
}

/// The run loop on the author's struct: the input as one step in place, then the inside steps round robin, as
/// `SystemScheduling` orders them, until none can run. Each step that said something delivers it with the machine at
/// the state after that step. False, with `machine` unchanged and nothing delivered, when the input does not run in
/// place: the caller then runs it the other way, which explains a refusal.
@_documentation(visibility: internal)
public func _runHeld<Machine: _HeldRunning>(
    _ machine: inout Machine, input: Machine.Action, committed: inout Int,
    deliver: ([Machine.Output], Machine) throws -> Void
) throws -> Bool {
    var model = try machine._heldLoaded()
    guard Machine._heldApply(input, on: &model) else { return false }
    committed += 1
    let turns = Machine._heldTurns
    var outputs = Machine._heldTakeOutputs(&model)
    if !outputs.isEmpty { try deliver(outputs, Machine._heldMachine(model)) }
    var order = SystemScheduling.firstOrder(count: turns.count)
    var taken = 0
    running: while true {
        for position in SystemScheduling.tryingOrder(order: order, oldestFirst: false)
        where Machine._heldTake(turns[position - 1], on: &model) {
            guard SystemScheduling.continuesRun(taken: taken) else {
                machine = Machine._heldMachine(model)
                throw MachineRunError.stillRunning(steps: taken)
            }
            order = SystemScheduling.afterRunning(position, in: order)
            taken += 1
            committed += 1
            outputs = Machine._heldTakeOutputs(&model)
            if !outputs.isEmpty { try deliver(outputs, Machine._heldMachine(model)) }
            continue running
        }
        break
    }
    machine = Machine._heldMachine(model)
    return true
}

/// Which of `count` outcomes a step that runs on a machine takes: the run's random pick (`ChoicePicker`). A run without
/// a picker never takes such a step on the author's struct (`MachineRun.run`), so the first is a stand-in.
@_documentation(visibility: internal)
public func _heldPick(below count: Int) -> Int {
    ChoicePicker.current?.index(below: count) ?? 0
}
