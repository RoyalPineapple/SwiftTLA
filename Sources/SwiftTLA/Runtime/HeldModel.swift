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
    /// Whether `model` said something since its outputs were last taken.
    static func _heldSaid(_ model: HeldModel) -> Bool
    /// Whether this machine and `other` are at the same state.
    func _heldSame(as other: Self) -> Bool
}

/// The run loop on the author's struct: the input, if any, as one step in place, then the inside steps round robin, as
/// `SystemScheduling` orders them, until none can run. Each step that said something delivers it with the machine at
/// the state after that step. False, with `machine` unchanged and nothing delivered, when the input does not run in
/// place: the caller then runs it the other way, which explains a refusal.
@_documentation(visibility: internal)
public func _runHeld<Machine: _HeldRunning>(
    _ machine: inout Machine, input: Machine.Action?, everyStep: Bool = false, committed: inout Int,
    deliver: ([Machine.Output], Machine) throws -> Void
) throws -> Bool {
    var model = try machine._heldLoaded()
    if let input {
        guard Machine._heldApply(input, on: &model) else { return false }
        committed += 1
    }
    let turns = Machine._heldTurns
    // The machine after a step holds what that step said, as the check's state after it does, so it is made before
    // the outputs leave the struct. A step that said nothing is delivered only when the caller watches every step.
    // The machine left at the end is the state after the last step, with what that step said, as the check's is.
    var last: Machine?
    func publish() throws -> Bool {
        let said = Machine._heldSaid(model)
        let after = said || everyStep ? Machine._heldMachine(model) : nil
        last = said ? after : nil
        let outputs = Machine._heldTakeOutputs(&model)
        if let after { try deliver(outputs, after) }
        return !outputs.isEmpty
    }
    if input != nil { _ = try publish() }
    var order = SystemScheduling.firstOrder(count: turns.count)
    var taken = 0
    // A turn that changes nothing and says nothing is no step: the checker sees it as stuttering. The struct cannot
    // tell what a step changed without a copy, so the run looks only when steps keep saying nothing: once a whole
    // round of them leaves the state as it was, it stops there. Steps that change the state and change it back stop
    // there too: the app may do less than the check allows.
    var silent: (since: Machine, steps: Int)?
    running: while true {
        // At the budget the run stops before taking another step, so the steps it took stand and no more.
        // Only an app's run comes here (it has a picker), and every app run stops at the step guard.
        if !SystemScheduling.continuesRun(taken: taken, guarded: true) {
            if Machine._heldIsQuiet(model) { break }
            machine = last ?? Machine._heldMachine(model)
            throw MachineRunError.stillRunning(steps: taken)
        }
        for position in SystemScheduling.tryingOrder(order: order, oldestFirst: false)
        where Machine._heldTake(turns[position - 1], on: &model) {
            order = SystemScheduling.afterRunning(position, in: order)
            taken += 1
            committed += 1
            if try publish() {
                silent = nil
            } else if let round = silent, round.steps >= turns.count {
                let now = Machine._heldMachine(model)
                if now._heldSame(as: round.since) { break running }
                silent = (now, 1)
            } else {
                silent = silent.map { ($0.since, $0.steps + 1) } ?? (Machine._heldMachine(model), 1)
            }
            continue running
        }
        break
    }
    machine = last ?? Machine._heldMachine(model)
    return true
}

/// Which of `count` outcomes a step that runs on a machine takes. Inside a check's script (the composer's `everyPick`),
/// a choice of the script, so the check sees every outcome; in an application's run, the run's random pick.
@_documentation(visibility: internal)
public func _heldPick(below count: Int) -> Int {
    if let script = ChoiceScript.current, let index = try? script.choose(among: count) { return index }
    if let picker = ChoicePicker.picking { return picker.index(below: count) }
    precondition(count == 1, "A step with several outcomes ran with neither an application's picker nor a check's script.")
    return 0
}
