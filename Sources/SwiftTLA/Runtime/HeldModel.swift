/// The run loop of the one runtime: a running model is the author's struct, driven through the one model protocol
/// (`_LinkedModel`), whose `_take` and `_apply` call the author's own methods in place. A model with `@Owned` members is
/// the same kind of thing as one without: its turns include each member's turns, taken through the member's property,
/// whose accessor hands what the member said to the holder's `@Outputs(of:)` method in the same step.
///
/// A machine (the generated one of a model, or the `SystemMachine` of a holder) hands the run its struct and stores the
/// struct back when someone needs the machine: a handler gets the state after the step that said something, and the
/// run leaves the state after its last step. The loop takes the input, if any, as one step, then the turns round robin,
/// as `SystemScheduling` orders them, until none can run. Each step that said something delivers it with the machine
/// at the state after that step.
///
/// False, with `machine` unchanged and nothing delivered, when the model does not run this way: its struct is not a
/// `_LinkedModel` whose inputs are the machine's actions and whose sayings are the machine's outputs (a model with
/// links says on them too), or the input is refused before any step. The caller then runs it the other way, which
/// explains the refusal.
@_documentation(visibility: internal)
public func _runOnModel<Machine: LiveMachine, Author>(
    _ machine: inout Machine, input: Machine.Action?, everyStep: Bool = false, committed: inout Int,
    loaded: Author, store: (Author) throws -> Machine, deliver: ([Machine.Output], Machine) throws -> Void
) throws -> Bool {
    guard let model = loaded as? any _LinkedModel else { return false }
    func opened<Model: _LinkedModel>(_ model: Model) throws -> Bool {
        guard Model._Input.self == Machine.Action.self, Model._Said.self == Machine.Output.self else { return false }
        var run = _ModelRun<Model, Machine>(model: model)
        return try run.run(&machine, input: input.map { $0 as! Model._Input }, everyStep: everyStep, committed: &committed,
                           store: { try store($0 as! Author) }, deliver: deliver)
    }
    return try opened(model)
}

/// One run on a model's struct (`_runOnModel`).
struct _ModelRun<Model: _LinkedModel, Machine: LiveMachine> {
    var model: Model

    /// Whether no turn of the model can run now: each is tried on a copy.
    func isQuiet(_ turns: [Model._Turn]) -> Bool {
        !turns.contains { turn in
            var copy = model
            return copy._take(turn)
        }
    }

    mutating func run(_ machine: inout Machine, input: Model._Input?, everyStep: Bool, committed: inout Int,
                      store: (Model) throws -> Machine, deliver: ([Machine.Output], Machine) throws -> Void) throws -> Bool {
        var turns = model._turnList
        var order = SystemScheduling.firstOrder(count: turns.count)
        var taken = 0
        // The machine after a step holds what that step said, as the check's state after it does, so it is made before
        // the outputs leave the struct. A step that said nothing is delivered only when the caller watches every step.
        // The machine left at the end is the state after the last step, with what that step said, as the check's is.
        var last: Machine?
        func publish() throws -> Bool {
            let said = !model._said.isEmpty
            let after = said || everyStep ? try store(model) : nil
            last = said ? after : nil
            let outputs = said ? model._said as! [Machine.Output] : []
            model._said.removeAll(keepingCapacity: true)
            if let after { try deliver(outputs, after) }
            return said
        }
        // A run without a picker, as the checker runs its engine models, takes only steps with one outcome: a step that
        // had several stops the run before it, with `ambiguousAction`.
        let ambiguity = ChoicePicker.current == nil ? Locked(false) : nil
        func taking(_ step: (inout Model) -> Bool) throws -> Bool {
            guard let ambiguity else { return step(&model) }
            // Such a step leaves the struct as it was (`_heldPick`), so the run stops at the state before it.
            let ran = _PickWithoutPicker.$ambiguous.withValue(ambiguity) { step(&model) }
            if ambiguity.withLock({ $0 }) {
                machine = try last ?? store(model)
                throw GeneratedMachineError.ambiguousAction
            }
            return ran
        }
        // A turn that changes nothing and says nothing is no step: the checker sees it as stuttering. The struct cannot
        // tell what a step changed without a copy, so the run looks only when steps keep saying nothing: once a whole
        // round of them leaves the state as it was, it stops there. Steps that change the state and change it back stop
        // there too: the app may do less than the check allows.
        func runTurns() throws {
            // A state is told apart by the struct's own key when the composer can read it, else by the stored machine.
            func key() throws -> AnyHashable {
                if let model = model as? any _LinkedComposable { return model._linkedKey }
                return AnyHashable(try store(model).snapshot)
            }
            var silent: (since: AnyHashable, steps: Int)?
            running: while true {
                // At the budget the run stops before taking another step, so the steps it took stand and no more.
                // An app's run stops at the step guard; the checker's run of an engine model (no picker) does not.
                if !SystemScheduling.continuesRun(taken: taken, guarded: ambiguity == nil) {
                    if isQuiet(turns) { return }
                    machine = try last ?? store(model)
                    throw MachineRunError.stillRunning(steps: taken)
                }
                for position in SystemScheduling.tryingOrder(order: order, oldestFirst: false)
                where try taking({ $0._take(turns[position - 1]) }) {
                    order = SystemScheduling.afterRunning(position, in: order)
                    taken += 1
                    committed += 1
                    if try publish() {
                        silent = nil
                    } else if let round = silent, round.steps >= turns.count {
                        let now = try key()
                        if now == round.since { return }
                        silent = (now, 1)
                    } else {
                        silent = try silent.map { ($0.since, $0.steps + 1) } ?? (key(), 1)
                    }
                    // A holder of copies has other turns once a copy comes or goes.
                    let now = model._turnList
                    if now.count != turns.count {
                        turns = now
                        order = SystemScheduling.firstOrder(count: turns.count)
                    } else {
                        turns = now
                    }
                    continue running
                }
                return
            }
        }
        if let input {
            // A holder takes an input only once its members are idle (`_inputsWaitForIdle`), as at its start: its turns
            // run first, until none can, and the input after them, as the check also allows.
            if Model._inputsWaitForIdle, !isQuiet(turns) { try runTurns() }
            guard try taking({ $0._apply(input) }) else {
                model._said.removeAll()
                guard taken > 0 else { return false }
                // The turns ran and the input still does not: the generic run, from the quiet state, says why.
                machine = try last ?? store(model)
                try MachineRun.run(&machine, input: input as? Machine.Action, committed: &committed,
                                   picking: ChoicePicker.current, deliver: deliver)
                return true
            }
            committed += 1
            _ = try publish()
        }
        try runTurns()
        machine = try last ?? store(model)
        return true
    }
}

/// Whether a step with several outcomes was taken by a run without a picker (`_heldPick`), which must stop before it.
enum _PickWithoutPicker {
    @TaskLocal static var ambiguous: Locked<Bool>?
}

/// Which of `count` outcomes a step that runs on a machine takes: the run's random pick (`ChoicePicker`). In a run
/// without a picker that takes only steps with one outcome (`_ModelRun`), nil for several: the step is not taken, and
/// the run stops before it. Elsewhere without a picker, the first.
@_documentation(visibility: internal)
public func _heldPick(below count: Int) -> Int? {
    if let picker = ChoicePicker.current { return picker.index(below: count) }
    if count > 1, let ambiguous = _PickWithoutPicker.ambiguous {
        ambiguous.withLock { $0 = true }
        return nil
    }
    return 0
}
