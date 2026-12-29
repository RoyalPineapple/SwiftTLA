/// Step the authored value in place. Publish a snapshot only when observed and
/// restore the last committed value on every exit, including a failed callback.
@_documentation(visibility: internal)
public func _runOnModel<Machine: LiveMachine, Author: _LinkedModel>(
    _ machine: inout Machine, input: Author._Input?, admitted: Bool = false, everyStep: Bool = false, guarded: Bool = true, committed: inout Int,
    schedule: inout _TurnOrder, services: ServiceCalls?, loaded: consuming Author, store: (Author) throws -> Machine, unmoved: ((Author) throws -> Machine)? = nil,
    deliver: ([Author._Said], Machine) throws -> Void
) throws {
    let bind = services?.gateway == nil ? nil : Author._bindServices
    func publish(_ value: Author, moved: Bool) throws -> Machine {
        var model = value
        try bind?(&model, nil)
        if !moved, let unmoved { return try unmoved(model) }
        return try store(model)
    }
    var run = _ModelRun(model: loaded, schedule: schedule)
    defer { schedule = run.schedule }
    if Machine.self is any ServiceMachine.Type, services == nil, ChoicePicker.current != nil {
        machine = try publish(run.model, moved: false)
        throw ServiceWithoutGateway(call: "\(Author.self)")
    }
    do {
        try bind?(&run.model, services)
        try run.run(&machine, input: input, admitted: admitted, everyStep: everyStep, guarded: guarded,
                    committed: &committed, services: services, store: publish, deliver: deliver)
    } catch {
        if !run.stored { machine = try publish(run.model, moved: run.moved) }
        throw error
    }
}

/// One run on a model's struct (`_runOnModel`).
struct _ModelRun<Model: _LinkedModel> {
    var model: Model
    var schedule = _TurnOrder()
    /// Fixed for the lifetime of this run. A dynamic population supplies nil.
    var fixedTurns: [Model._Turn]? = Model._fixedTurns
    /// Whether the run has left `machine` at a state of its own; until then whoever ran it stores the struct there.
    var stored = false
    /// Whether the run has taken a step.
    var moved = false

    /// Judge the settled root after routing. A child can move and have its
    /// output consumed without changing the enclosing model. Reading a
    /// service reply still counts even when the value is unchanged.
    func isQuiet(_ turns: [Model._Turn], services: ServiceCalls? = nil, taking take: (inout Model, Model._Turn) throws -> Bool = {
        try $0._take($1, includeStutters: false)
    }) throws -> Bool {
        for turn in turns {
            let moves = try firstBinding {
                var copy = model
                let ran: Bool
                if let services {
                    let (result, replies) = try services.reading(0) { try take(&copy, turn) }
                    if !replies.isEmpty { return true }
                    ran = result
                } else {
                    ran = try take(&copy, turn)
                }
                return ran && (!copy._said.isEmpty || !model._sameTurnState(as: copy))
            }
            if moves { return false }
        }
        return true
    }

    mutating func run<Machine: LiveMachine>(_ machine: inout Machine, input: Model._Input?, admitted: Bool, everyStep: Bool, guarded: Bool, committed: inout Int,
                                            services: ServiceCalls?, store: (Model, Bool) throws -> Machine,
                                            deliver: ([Model._Said], Machine) throws -> Void) throws {
        // The machine after a step holds what that step said, as the check's state after it does, so it is made before
        // the outputs leave the struct. A step that said nothing is delivered only when the caller watches every step.
        // The machine left at the end is the state after the last step, with what that step said, as the check's is.
        var last: Machine?
        // The root actor already checked the fixed external domain. Keep legacy
        // retry admission until the busy and internal-domain comparison.
        var alreadyAdmitted = admitted
        var refusal = RefusalReasons.unexplained
        let apply: ((inout Model) throws -> Bool)? = input.map { input in
            { model in
                let (ran, reason) = RefusalReasons.collecting { model._apply(input, admitted: alreadyAdmitted) }
                alreadyAdmitted = false
                if !ran { refusal = reason }
                return ran
            }
        }
        let accepted = try drive(guarded: guarded, committed: &committed, services: services, apply: apply, take: {
            try $0._take($1, includeStutters: false, services: services)
        }, publish: { model in
            let said = !model._said.isEmpty
            let after = said || everyStep ? try store(model, true) : nil
            last = said ? after : nil
            let outputs = model._said
            model._said.removeAll(keepingCapacity: true)
            if let after { try deliver(outputs, after) }
        }, settle: { model, moved in
            machine = try last ?? store(model, moved)
        })
        guard accepted else { throw GeneratedMachineError.noMatchingSuccessor(reason: refusal) }
    }

    /// The caller consumes each step's outputs before the next turn and keeps the final state in its own form.
    /// Only the quietness probe compares states, and only after a silent turn could have moved.
    mutating func drive(guarded: Bool, committed: inout Int, services: ServiceCalls? = nil,
                        apply: ((inout Model) throws -> Bool)? = nil,
                        take: (inout Model, Model._Turn) throws -> Bool = { try $0._take($1, includeStutters: false) },
                        publish step: (inout Model) throws -> Void, settle: (Model, Bool) throws -> Void) throws -> Bool {
        var roster = TurnRoster(model, fixed: fixedTurns)
        let oldest = Model._requiresOldestFirst
        var active = oldest ? schedule : _TurnOrder()
        defer { schedule = active }
        var execution = LiveExecution(stepLimit: guarded ? SystemScheduling.maximumInsideSteps() : Int.max)
        func settled() throws {
            try settle(model, moved)
            stored = true
        }
        func publish() throws {
            moved = true
            try step(&model)
            // An input or an internal turn can replace a copy without changing
            // the number of turns. Keep the order, but use the new bindings.
            if !roster.fixed {
                roster = TurnRoster(model, fixed: nil)
            }
        }
        // A run without a picker, as the checker runs its engine models, takes only steps with one outcome: a step that
        // had several stops the run before it, with `ambiguousAction`.
        let attempts = ChoicePicker.picking.map(ChoicePicker.Attempts.init)
        let ambiguity = attempts == nil ? Locked(false) : nil
        func taking(_ step: (inout Model) throws -> Bool) throws -> Bool {
            if let attempts { return try attempts.take { try step(&model) } }
            guard let ambiguity else { return false }
            // Such a step leaves the struct as it was, so the run stops at the state before it.
            let ran = try _PickWithoutPicker.$ambiguous.withValue(ambiguity) { try step(&model) }
            if ambiguity.withLock({ $0 }) {
                try settled()
                throw GeneratedMachineError.ambiguousAction
            }
            return ran
        }
        // A turn that changes nothing and says nothing is no step: the checker sees it as stuttering. Each turn says
        // so itself: `_take` is false for it, in place (`_heldTake` compares what it wrote) and on a copy (which
        // keeps only the outcomes that move). So `taken` counts steps, and at the guard the run stops only when a turn
        // could still move.
        // A turn that read a service's reply has heard from outside, so it is a step even when it changes nothing, and
        // taking it uses the reply up: its process asks again (`MachineRun.moves`).
        func turn(_ position: Int) throws -> Bool {
            guard let services else { return try taking { try roster.take(position, on: &$0, using: take) } }
            var consumed: Set<String> = []
            let moved = try taking { model in
                try roster.take(position, on: &model) { value, binding in
                    let (ran, replies) = try services.reading(position) { try take(&value, binding) }
                    guard ran || !replies.isEmpty else { return false }
                    consumed = replies
                    return true
                }
            }
            guard moved else { return false }
            services.taken(consumed)
            return true
        }
        let accepted = try LiveExecution.drive(input: apply != nil, committed: &committed) { demand in
            guard let apply else { throw ExplorationError.configurationMismatch }
            if demand == .offer, roster.count != 0,
               try !isQuiet(roster.turns.filter(Model._holdsActions), services: services, taking: take) {
                let possible = try firstBinding {
                    var trial = model
                    return try apply(&trial)
                }
                return possible ? .waiting : .quiet
            }
            return try taking(apply) ? .moved : .quiet
        } turn: { _ in
            if execution.committed == execution.stepLimit {
                if try isQuiet(roster.turns, services: services, taking: take) { return .quiet }
                try settled()
                throw MachineRunError.stillRunning(steps: execution.committed)
            }
            if let addresses = roster.addresses { active.reconcile(addresses) }
            let selected = try execution.next(count: roster.count, order: &active.positions,
                                              oldestFirst: oldest) { position, _ -> Void? in
                try turn(position) ? () : nil
            }
            return selected == nil ? .quiet : .moved
        } publish: {
            try publish()
        }
        try settled()
        return accepted
    }
}

/// Whether a step with several outcomes was taken by a run without a picker, which must stop before it.
enum _PickWithoutPicker {
    @TaskLocal static var ambiguous: Locked<Bool>?
}

/// Whether the current run takes only steps with one outcome (`_PickWithoutPicker`).
@usableFromInline var _tracksAmbiguousPicks: Bool { _PickWithoutPicker.ambiguous != nil }

/// Records that a step with several outcomes was refused in a run that takes only steps with one.
@usableFromInline func _noteAmbiguousPick() { _PickWithoutPicker.ambiguous?.withLock { $0 = true } }

/// Whether a turn that ran is a step (`SystemScheduling.isMove`): it changed the state or said something.
@_documentation(visibility: internal)
public func _isMove(changed: Bool, said: Bool) -> Bool {
    SystemScheduling.isMove(changed: changed, said: said)
}

extension _OwnedTurn {
    /// A process family can have no bindings, or many bindings at the one site.
    func record(in addresses: inout [_OwnedTurn?]) {
        guard number > addresses.count else { return }
        while number > addresses.count + 1 { addresses.append(nil) }
        addresses.append(self)
    }
}

/// The scheduler rotates sites. Bindings of one site are alternatives, including
/// when the site is reached through several owned members or has no instances.
struct TurnRoster<Model: _LinkedModel> {
    let count: Int
    let turns: [Model._Turn]
    private let offsets: [Int]
    let fixed: Bool
    let addresses: [_OwnedTurn?]?

    init(_ model: borrowing Model, fixed sites: [Model._Turn]?) {
        if let sites {
            turns = sites
            count = sites.count
            offsets = []
            fixed = true
            addresses = nil
            return
        }
        fixed = false
        let identifying = Model._requiresOldestFirst && Model._Turn.self == _OwnedTurn.self
        var sites: [_OwnedTurn?] = []
        var list: [Model._Turn] = []
        var starts: [Int] = []
        let width = model._turnSites { turn in
            let index = list.count
            if Model._Turn.self == _OwnedTurn.self, let owned = turn as? _OwnedTurn {
                if identifying { owned.record(in: &sites) }
                let position = owned.number - 1
                if position != index || !starts.isEmpty {
                    if starts.isEmpty { starts = Array(0...index) }
                    while starts.count <= position { starts.append(index) }
                    if starts.count == position + 1 {
                        starts.append(index + 1)
                    } else {
                        starts[position + 1] = index + 1
                    }
                }
            }
            list.append(turn)
        }
        if identifying { while sites.count < width { sites.append(nil) } }
        addresses = identifying ? sites : nil
        count = width
        turns = list
        offsets = starts
    }

    func take(_ position: Int, on model: inout Model, using attempt: (inout Model, Model._Turn) throws -> Bool) throws -> Bool {
        let index = position - 1
        if offsets.isEmpty { return try index < turns.count && attempt(&model, turns[index]) }
        guard offsets.indices.contains(position) else { return false }
        let range = offsets[index]..<offsets[position]
        if range.isEmpty { return false }
        if range.count == 1 { return try attempt(&model, turns[range.lowerBound]) }
        if let picker = ChoicePicker.picking {
            let start = picker.index(below: range.count)
            for offset in 0..<range.count {
                let binding = range.lowerBound + (start + offset) % range.count
                if try attempt(&model, turns[binding]) { return true }
            }
            return false
        }
        // Without a picker only a unique legal outcome may commit.
        var chosen: Model?
        for turn in turns[range] {
            var next = model
            let ran = try attempt(&next, turn)
            if _PickWithoutPicker.ambiguous?.withLock({ $0 }) == true { return false }
            guard ran else { continue }
            if chosen != nil {
                _noteAmbiguousPick()
                return false
            }
            chosen = next
        }
        guard let chosen else { return false }
        model = chosen
        return true
    }
}
