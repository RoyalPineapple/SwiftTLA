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
/// links says on them too), a holder's members are still busy when the input comes, or the input does not run in
/// place. The caller then runs it the other way, which explains a refusal.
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
        if let input {
            // A holder takes an input only once its members are idle (`_inputsWaitForIdle`); one that is not yet runs
            // the other way, where its turns run first.
            if Model._inputsWaitForIdle, !isQuiet(turns) { return false }
            guard model._apply(input) else {
                model._said.removeAll()
                return false
            }
            committed += 1
        }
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
            if !SystemScheduling.continuesRun(taken: taken) {
                if isQuiet(turns) { break }
                machine = try last ?? store(model)
                throw MachineRunError.stillRunning(steps: taken)
            }
            for position in SystemScheduling.tryingOrder(order: order, oldestFirst: false)
            where model._take(turns[position - 1]) {
                order = SystemScheduling.afterRunning(position, in: order)
                taken += 1
                committed += 1
                if try publish() {
                    silent = nil
                } else if let round = silent, round.steps >= turns.count {
                    let now = try store(model)
                    if now.snapshot == round.since.snapshot { break running }
                    silent = (now, 1)
                } else {
                    silent = try silent.map { ($0.since, $0.steps + 1) } ?? (store(model), 1)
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
            break
        }
        machine = try last ?? store(model)
        return true
    }
}

/// Which of `count` outcomes a step that runs on a machine takes: the run's random pick (`ChoicePicker`). A run without
/// a picker never takes such a step on the author's struct (`MachineRun.run`), so the first is a stand-in.
@_documentation(visibility: internal)
public func _heldPick(below count: Int) -> Int {
    ChoicePicker.current?.index(below: count) ?? 0
}
