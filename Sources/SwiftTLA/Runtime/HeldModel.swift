/// Step the authored value in place. Publish a snapshot only when observed and
/// restore the last committed value on every exit, including a failed callback.
@_documentation(visibility: internal)
public func _runOnModel<Machine: LiveMachine, Author: _LinkedModel>(
    _ machine: inout Machine, input: Author._Input?, cursor: _AuthoredCursor, admitted: Bool = false, everyStep: Bool = false,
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
    do {
        try bind?(&run.model, services)
    } catch {
        // Unbinding cannot replace the original gateway error.
        if let restored = try? publish(run.model, moved: false) { machine = restored }
        throw error
    }
    try run.run(&machine, input: input, picking: cursor.picker, admitted: admitted, everyStep: everyStep,
                services: services, store: publish, deliver: deliver)
}

/// One run on a model's struct (`_runOnModel`).
struct _ModelRun<Model: _LinkedModel> {
    var model: Model
    var schedule = _TurnOrder()
    /// Fixed for the lifetime of this run. A dynamic population supplies nil.
    var fixedTurns: [Model._Turn]? = Model._fixedTurns

    mutating func run<Machine: LiveMachine>(_ machine: inout Machine, input: Model._Input?, picking picker: ChoicePicker?, admitted: Bool, everyStep: Bool,
                                            services: ServiceCalls?, store: (Model, Bool) throws -> Machine,
                                            deliver: ([Model._Said], Machine) throws -> Void) throws {
        // The machine after a step holds what that step said, as the check's state after it does, so it is made before
        // the outputs leave the struct. A step that said nothing is delivered only when the caller watches every step.
        // The machine left at the end is the state after the last step, with what that step said, as the check's is.
        var last: Machine?
        var refusal = RefusalReasons.unexplained
        let apply: ((inout Model, ChoiceScript) throws -> Bool)? = input.map { input in
            { model, choices in model._apply(input, admitted: admitted, choices: choices, assertions: nil) }
        }
        let accepted = try Self.advance(&model, fixed: fixedTurns, order: &schedule, picking: picker, services: services,
                                        apply: apply, refused: { refusal = $0 }, take: {
            try $0._take($1, includeStutters: false, services: services, choices: $2, assertions: nil)
        }, publish: { model in
            let said = !model._said.isEmpty
            last = nil
            let after = said || everyStep ? try store(model, true) : nil
            if said { last = after }
            let outputs = model._said
            model._said.removeAll(keepingCapacity: true)
            if let after {
                do { try deliver(outputs, after) } catch {
                    // Reuse even a silent, observed snapshot if its observer failed.
                    last = after
                    throw error
                }
            }
        }, settle: { model, moved in
            machine = try last ?? store(model, moved)
        })
        guard accepted else { throw GeneratedMachineError.noMatchingSuccessor(reason: refusal) }
    }

    /// The caller consumes each step's outputs before the next turn and keeps the final state in its own form.
    mutating func drive(services: ServiceCalls? = nil, picking picker: ChoicePicker? = nil,
                        apply: ((inout Model, ChoiceScript) throws -> Bool)? = nil,
                        take: (inout Model, Model._Turn, ChoiceScript) throws -> Bool,
                        publish step: (inout Model) throws -> Void, settle: (Model, Bool) throws -> Void) throws -> Bool {
        try schedule.withRun(.actor) { active in
            try Self.advance(&model, fixed: fixedTurns, order: &active, picking: picker, services: services,
                             apply: apply, take: take, publish: step, settle: settle)
        }
    }

    private static func advance(_ model: inout Model, fixed: [Model._Turn]?, order: inout _TurnOrder,
                                picking picker: ChoicePicker?, services: ServiceCalls?, apply: ((inout Model, ChoiceScript) throws -> Bool)?,
                                refused: ((String) -> Void)? = nil,
                                take: (inout Model, Model._Turn, ChoiceScript) throws -> Bool,
                                publish step: (inout Model) throws -> Void, settle: (Model, Bool) throws -> Void) throws -> Bool {
        var roster = TurnRoster(model, fixed: fixed)
        let oldest = Model._requiresOldestFirst
        func publish() throws {
            try step(&model)
            // An input or an internal turn can replace a copy without changing
            // the number of turns. Keep the order, but use the new bindings.
            if !roster.fixed {
                roster = TurnRoster(model, fixed: nil)
            }
        }
        // A run without a picker, as the checker runs its engine models, takes only steps with one outcome: a step that
        // had several stops the run before it, with `ambiguousAction`.
        let attempts = picker.map(ChoicePicker.Attempts.init)
        lazy var strict = ChoiceScript(single: true)
        func taking(_ step: (inout Model, ChoicePicker?) throws -> Bool) throws -> Bool {
            if let attempts { return try attempts.take { try step(&model, $0) } }
            // The single-choice cursor refuses the first ambiguous pick. A generated
            // guard may translate that refusal to false, so inspect it before commit.
            let ran = try step(&model, nil)
            if strict.ambiguous { throw GeneratedMachineError.ambiguousAction }
            return ran
        }
        // A turn that changes nothing and says nothing is no step: the checker sees it as stuttering. Each turn says
        // so itself: `_take` is false for it, in place (`_heldTake` compares what it wrote) and on a copy (which
        // keeps only the outcomes that move). So the budget counts steps, and at the guard the run stops only when a turn
        // could still move.
        // A turn that read a service's reply has heard from outside, so it is a step even when it changes nothing, and
        // taking it uses the reply up: its process asks again.
        func turn(_ position: Int) throws -> Bool {
            guard let services else {
                return try taking { try roster.take(position, on: &$0, picking: $1, strict: strict, using: take) }
            }
            var consumed: ServiceCalls.Reads = [:]
            let moved = try taking { model, trial in
                try roster.take(position, on: &model, picking: trial, strict: strict) { value, binding, choices in
                    let (ran, replies) = try services.reading(position) { try take(&value, binding, choices) }
                    guard ran || !replies.isEmpty else { return false }
                    consumed = replies
                    return true
                }
            }
            guard moved else { return false }
            services.taken(consumed)
            return true
        }
        return try order.drive(input: apply != nil, oldestFirst: oldest) {
            guard let apply else { throw ExplorationError.configurationMismatch }
            func offer() throws -> Bool {
                try taking { model, trial in
                    guard let trial else { return try apply(&model, strict) }
                    return try firstBinding(picking: trial) { try apply(&model, $0) }
                }
            }
            guard let refused else { return try offer() }
            // One explanation covers all alternatives, regardless of shuffled order.
            let (accepted, reason) = try RefusalReasons.collecting(offer)
            if !accepted { refused(reason) }
            return accepted
        } turn: { active in
            if let addresses = roster.addresses { try active.reconcile(addresses) }
            let selected = try active.execution.next(count: roster.count, oldestFirst: oldest) { position, admitted -> Void? in
                if !admitted {
                    guard try roster.canMove(at: position, on: model, services: services, using: take) else { return nil }
                    return ()
                }
                return try turn(position) ? () : nil
            }
            return selected != nil
        } publish: {
            try publish()
        } settle: { moved in
            try settle(model, moved)
        }
    }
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
    private let turns: [Model._Turn]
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

    private func bindings(at position: Int) -> ArraySlice<Model._Turn> {
        let index = position - 1
        if offsets.isEmpty { return turns.dropFirst(index).prefix(1) }
        guard offsets.indices.contains(position) else { return [] }
        return turns[offsets[index]..<offsets[position]]
    }

    /// The scheduler still asks the same site at the budget boundary. A
    /// possible move on a detached value is enough. Never draw or consume.
    func canMove(at position: Int, on model: Model, services: ServiceCalls? = nil,
                 using attempt: (inout Model, Model._Turn, ChoiceScript) throws -> Bool) throws -> Bool {
        for turn in bindings(at: position) {
            let moves = try firstBinding { choices in
                var copy = model
                if let services {
                    let (ran, replies) = try services.reading(position) { try attempt(&copy, turn, choices) }
                    return ran || !replies.isEmpty
                }
                return try attempt(&copy, turn, choices)
            }
            if moves { return true }
        }
        return false
    }

    func visit(at position: Int, picking picker: ChoicePicker?, _ offer: (Model._Turn) throws -> Bool) rethrows {
        let bindings = bindings(at: position)
        let offset = bindings.count > 1 ? picker?.index(below: bindings.count) ?? 0 : 0
        for binding in bindings.dropFirst(offset) {
            if try !offer(binding) { return }
        }
        for binding in bindings.prefix(offset) {
            if try !offer(binding) { return }
        }
    }

    func take(_ position: Int, on model: inout Model, picking picker: ChoicePicker?, strict: @autoclosure () -> ChoiceScript,
              using attempt: (inout Model, Model._Turn, ChoiceScript) throws -> Bool) throws -> Bool {
        let bindings = bindings(at: position)
        guard let first = bindings.first else { return false }
        if let picker {
            var moved = false
            try visit(at: position, picking: picker) { turn in
                moved = try firstBinding(picking: picker) { try attempt(&model, turn, $0) }
                return !moved
            }
            return moved
        }
        let choices = strict()
        if bindings.count == 1 { return try attempt(&model, first, choices) }
        // Without a picker only a unique legal outcome may commit.
        var chosen: Model?
        for turn in bindings {
            var next = model
            let ran = try attempt(&next, turn, choices)
            if choices.ambiguous { return false }
            guard ran else { continue }
            if chosen != nil { throw GeneratedMachineError.ambiguousAction }
            chosen = next
        }
        guard let chosen else { return false }
        model = chosen
        return true
    }
}
