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
/// links says on them too). A supported run reports a refusal from the attempted input itself.
@_documentation(visibility: internal)
public func _runOnModel<Machine: LiveMachine, Author>(
    _ machine: inout Machine, input: Machine.Action?, admitted: Bool = false, everyStep: Bool = false, guarded: Bool = true, committed: inout Int,
    loaded: consuming Author, store: (Author) throws -> Machine, unmoved: ((Author) throws -> Machine)? = nil,
    deliver: ([Machine.Output], Machine) throws -> Void
) throws -> Bool {
    // The caller may have taken the struct's collections out of `machine`, so that the run's struct holds their buffers
    // alone and a step changes them where they are, with no copy. So every way out stores the struct back. A run that
    // took no step stores it with `unmoved`, which keeps what the machine's last step said, so the machine is as it was.
    func kept(_ model: Author) throws -> Machine { try unmoved?(model) ?? store(model) }
    guard let type = Author.self as? any _LinkedModel.Type, type._holdsTurnState else {
        machine = try kept(loaded)
        return false
    }
    let model = loaded as! any _LinkedModel
    func opened<Model: _LinkedModel>(_ model: consuming Model) throws -> Bool {
        guard Model._Input.self == Machine.Action.self, Model._Said.self == Machine.Output.self else {
            machine = try kept(model as! Author)
            return false
        }
        var run = _ModelRun(model: model)
        // A run of the app answers a service call only from its gateway: without one it stops before any step, rather
        // than wait for a reply that cannot come.
        if Machine.self is any ServiceMachine.Type, ServiceCalls.current == nil, ChoicePicker.current != nil {
            machine = try kept(run.model as! Author)
            throw ServiceWithoutGateway(call: "\(Author.self)")
        }
        do {
            return try run.run(&machine, input: input.map { $0 as! Model._Input }, admitted: admitted, everyStep: everyStep, guarded: guarded,
                               committed: &committed, store: { try store($0 as! Author) },
                               unmoved: { try kept($0 as! Author) }, deliver: deliver)
        } catch {
            if !run.stored { machine = try run.moved ? store(run.model as! Author) : kept(run.model as! Author) }
            throw error
        }
    }
    return try opened(model)
}

/// One run on a model's struct (`_runOnModel`).
struct _ModelRun<Model: _LinkedModel> {
    var model: Model
    /// Whether the run has left `machine` at a state of its own; until then whoever ran it stores the struct there.
    var stored = false
    /// Whether the run has taken a step.
    var moved = false

    /// Whether no turn of the model can move now: each is tried on a copy. A turn that writes a collection answers that
    /// it ran without comparing (`memberInPlaceTurn`), so a turn that ran is a move only when it read a reply, said
    /// something or the stored state differs.
    func isQuiet(_ turns: [Model._Turn]) -> Bool {
        // A turn tried on a copy reads a reply under no turn's number, so taking another turn never uses it up.
        let services = ServiceCalls.current
        services?.reading(0)
        for turn in turns {
            let read = services?.answersRead
            var copy = model
            guard copy._take(turn) else { continue }
            if !copy._said.isEmpty || services?.answersRead != read { return false }
            if !model._sameTurnState(as: copy) { return false }
        }
        return true
    }

    mutating func run<Machine: LiveMachine>(_ machine: inout Machine, input: Model._Input?, admitted: Bool, everyStep: Bool, guarded: Bool, committed: inout Int,
                                            store: (Model) throws -> Machine, unmoved: (Model) throws -> Machine,
                                            deliver: ([Machine.Output], Machine) throws -> Void) throws -> Bool {
        // The machine after a step holds what that step said, as the check's state after it does, so it is made before
        // the outputs leave the struct. A step that said nothing is delivered only when the caller watches every step.
        // The machine left at the end is the state after the last step, with what that step said, as the check's is.
        var last: Machine?
        // An actor has already checked its incoming arguments. If the busy rule runs a
        // turn before the real call, the domain may have changed since that check.
        var alreadyAdmitted = admitted
        var refusal = RefusalReasons.unexplained
        let accepted = try drive(input: input, guarded: guarded, committed: &committed, apply: { model, input in
            let (ran, reason) = RefusalReasons.collecting { model._apply(input, admitted: alreadyAdmitted) }
            alreadyAdmitted = false
            if !ran { refusal = reason }
            return ran
        }, publish: { model in
            let said = !model._said.isEmpty
            let after = said || everyStep ? try store(model) : nil
            last = said ? after : nil
            let outputs = said ? model._said as! [Machine.Output] : []
            model._said.removeAll(keepingCapacity: true)
            if let after { try deliver(outputs, after) }
        }, settle: { model, moved in
            machine = try last ?? (moved ? store(model) : unmoved(model))
        })
        guard accepted else { throw GeneratedMachineError.noMatchingSuccessor(reason: refusal) }
        return true
    }

    /// The caller consumes each step's outputs before the next turn and keeps the final state in its own form.
    /// Only the quietness probe compares states, and only after a silent turn could have moved.
    mutating func drive(input: Model._Input?, guarded: Bool, committed: inout Int,
                        apply: (inout Model, Model._Input) -> Bool = { $0._apply($1) },
                        publish step: (inout Model) throws -> Void, settle: (Model, Bool) throws -> Void) throws -> Bool {
        var turns = model._turnList
        var order = SystemScheduling.firstOrder(count: turns.count)
        var taken = 0
        func settled() throws {
            try settle(model, moved)
            stored = true
        }
        func publish() throws {
            moved = true
            try step(&model)
        }
        // A run without a picker, as the checker runs its engine models, takes only steps with one outcome: a step that
        // had several stops the run before it, with `ambiguousAction`.
        let ambiguity = ChoicePicker.picking == nil ? Locked(false) : nil
        func taking(_ step: (inout Model) -> Bool) throws -> Bool {
            guard let ambiguity else { return step(&model) }
            // Such a step leaves the struct as it was (`_heldPick`), so the run stops at the state before it.
            let ran = _PickWithoutPicker.$ambiguous.withValue(ambiguity) { step(&model) }
            if ambiguity.withLock({ $0 }) {
                try settled()
                throw GeneratedMachineError.ambiguousAction
            }
            return ran
        }
        // A turn that changes nothing and says nothing is no step: the checker sees it as stuttering. Each turn says
        // so itself: `_take` is false for it, in place (`_authoredTurn` compares what it wrote) and on a copy (which
        // keeps only the outcomes that move). So `taken` counts steps, and at the guard the run stops only when a turn
        // could still move.
        // A turn that read a service's reply has heard from outside, so it is a step even when it changes nothing, and
        // taking it uses the reply up: its process asks again (`MachineRun.moves`).
        let services = ServiceCalls.current
        func turn(_ position: Int) throws -> Bool {
            guard let services else { return try taking { $0._take(turns[position - 1]) } }
            services.reading(position)
            let read = services.answersRead
            guard try taking({ $0._take(turns[position - 1]) }) || services.answersRead > read else { return false }
            services.taken(position)
            return true
        }
        func runTurns() throws {
            running: while true {
                // At the budget the run stops before taking another step, so the steps it took stand and no more.
                if !SystemScheduling.continuesRun(taken: taken, guarded: guarded) {
                    if isQuiet(turns) { return }
                    try settled()
                    throw MachineRunError.stillRunning(steps: taken)
                }
                for position in SystemScheduling.tryingOrder(order: order, oldestFirst: false) where try turn(position) {
                    order = SystemScheduling.afterRunning(position, in: order)
                    taken += 1
                    committed += 1
                    try publish()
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
            // A model takes no input while a turn that holds back its actions can move (`_LinkedModel._holdsActions`,
            // an owned member's): its turns run first, until none can, and the input after them, as the check allows.
            // Only an input that the busy rule alone holds back waits for them: one the model refuses for its own reason
            // is refused with the machine as it was, and the turns stay pending (tried on a copy, which a refusal leaves
            // unwritten anyway).
            if !isQuiet(turns.filter(Model._holdsActions)) {
                var trial = model
                guard apply(&trial, input) else {
                    try settled()
                    return false
                }
                try runTurns()
            }
            guard try taking({ apply(&$0, input) }) else {
                // Every refusal comes before the step's first write (a refusal after one is a compile error), so the
                // struct is the state after the turns, which the check also reaches, with what the last step said. When
                // no turn ran, that is the machine exactly as it was.
                try settled()
                return false
            }
            committed += 1
            try publish()
        }
        try runTurns()
        try settled()
        return true
    }
}

/// Whether a step with several outcomes was taken by a run without a picker (`_heldPick`), which must stop before it.
enum _PickWithoutPicker {
    @TaskLocal static var ambiguous: Locked<Bool>?
}

/// Whether the current run takes only steps with one outcome (`_PickWithoutPicker`).
@usableFromInline var _tracksAmbiguousPicks: Bool { _PickWithoutPicker.ambiguous != nil }

/// Records that a step with several outcomes was refused in a run that takes only steps with one.
@usableFromInline func _noteAmbiguousPick() { _PickWithoutPicker.ambiguous?.withLock { $0 = true } }

/// Which of `count` outcomes a step that runs on a machine takes. Inside a check's script (the composer's `everyPick`),
/// a choice of the script, so the check sees every outcome; in an application's run, the run's random pick
/// (`ChoicePicker`). In a run without a picker that takes only steps with one outcome (`_ModelRun`), nil for several:
/// the step is not taken, and the run stops before it. Anywhere else a step with several outcomes stops the program: it
/// never takes the first silently.
@_documentation(visibility: internal)
public func _heldPick(below count: Int) -> Int? {
    if let script = ChoiceScript.current, let index = try? script.choose(among: count) { return index }
    if let picker = ChoicePicker.picking { return picker.index(below: count) }
    if count > 1, let ambiguous = _PickWithoutPicker.ambiguous {
        ambiguous.withLock { $0 = true }
        return nil
    }
    precondition(count == 1, "A step with several outcomes ran with neither an application's picker nor a check's script.")
    return 0
}

/// Whether a turn that ran is a step (`SystemScheduling.isMove`): it changed the state or said something.
@_documentation(visibility: internal)
public func _isMove(changed: Bool, said: Bool) -> Bool {
    SystemScheduling.isMove(changed: changed, said: said)
}
