/// One concrete source, including its configuration and private control. Only
/// a demand for a particular site creates a prefix. Never use a projected key.
final class OwnedReadinessReuse<Spec: SystemSpecification>: Sendable {
    fileprivate enum Site: Hashable, Sendable {
        case turn(_OwnedTurn)
        case input(Spec.Action, ordinal: Int)
    }

    fileprivate struct Success: Sendable {
        let attempt: Int
        let value: any _LinkedComposable
        let reply: TransitionEffectObservation?
        let run: ChoiceScript.Run
        let taken: [HandlerInvocation]?
    }

    fileprivate struct Prefix: Sendable {
        var attempts = 0
        var successes: [Success?] = []
        var failures: [_AuthoredAssertions.AssertionPlace] = []
        var reported: [OwnedAssertion] = []
        var continuation: ChoiceScript.Run?
        var exhausted = false
    }

    fileprivate enum Entry: Sendable {
        case pending(Prefix)
        case consumed(Bool)
    }

    fileprivate let sites = Locked<[Site: Entry]>([:])
    let multipleMatches: Locked<Bool>?

    init(multipleMatches: Locked<Bool>? = nil) { self.multipleMatches = multipleMatches }

    fileprivate func save(_ prefix: Prefix, at site: Site) {
        sites.withLock { $0[site] = .pending(prefix) }
    }

    func completed() -> _OwnedReadiness {
        let turns = sites.withLock { entries -> [_OwnedTurn] in
            defer { entries.removeAll() }
            return entries.compactMap { site, value in
                guard case .turn(let turn) = site, case .consumed(true) = value else { return nil }
                return turn
            }
        }
        return .init(turns: turns.sorted { $0.number < $1.number })
    }

    func discard() {
        sites.withLock { $0.removeAll() }
    }
}

/// Checking enumerates the same operations that _ModelRun selects. Keep every
/// occurrence here. The public successor visitor projects distinct transitions.
extension SystemSnapshot {
    enum Row {
        case value(any _LinkedComposable)
        case linked(SystemModels, Shape)
    }

    var row: Row { row(identifying: false) }

    private func row(identifying: Bool) -> Row {
        if let root = snapshot.owned { return .value(root) }
        let models = snapshot.models
        return .linked(models, shape(for: models.members, identifying: identifying))
    }

    /// All sites tried before the next commit share one source and the same live copy identities.
    func schedulingRow(identifying: Bool) -> (Row, SystemStepLayout) {
        let source = row(identifying: identifying)
        switch source {
        case .value(let root): return (source, .owned(root, identifying: identifying))
        case .linked(_, let shape): return (source, shape.layout)
        }
    }

    func candidates(inputsOnly: Bool) throws -> [Action] {
        var result: [Action] = []
        try visitBindings(row, selected: nil, room: { true }, candidatesOnly: true, inputsOnly: inputsOnly) { event in
            if case .attempt(let action) = event { result.append(action) }
            return true
        }
        return result
    }

    /// A live read needs one witness per site. An explicit idle check must also
    /// demand the remaining alternatives for faults, even after a silent success.
    func observeOwned<Root: _LinkedComposable>(
        _ root: Root, exhaustive: Bool, reuse: OwnedReadinessReuse<Spec>? = nil,
        inspectedSites: [Int: Bool] = [:]
    ) throws -> _OwnedReadiness {
        var enabled: [_OwnedTurn] = []
        try visitBindings(.value(root), selected: nil, room: { true }, inputs: false,
                          resuming: reuse == nil ? .readiness : nil, reuse: reuse, exhaustive: exhaustive,
                          inspectedSites: inspectedSites, enabled: { if let site = $0 { enabled.append(site) } }) { _ in true }
        return _OwnedReadiness(turns: enabled)
    }

    /// ENABLED asks for raw success before priority or movement filtering.
    func hasOwnedBinding<Root: _LinkedComposable>(
        _ root: Root, selected action: Action, inside: Int? = nil, reuse: OwnedReadinessReuse<Spec>? = nil,
        inspectedSites: [Int: Bool] = [:], query: _AuthoredCursor.Query = .observation
    ) throws -> Bool {
        var found = false
        try visitBindings(.value(root), selected: action, room: { true }, inside: inside,
                          resuming: reuse == nil ? query.probe ?? .readiness : nil, reuse: reuse,
                          inspectedSites: inspectedSites, query: query, enabled: { _ in found = true }) { _ in true }
        return found
    }

    enum InputSource {
        case roster, external, bound
    }

    /// Visit outside bindings first, then each declared turn in roster order.
    func visitBindings(
        _ row: Row, selected: Action?, room: () throws -> Bool, inside: Int? = nil, inputs: Bool = true,
        resuming cursor: _AuthoredCursor? = nil, source: InputSource = .roster, qualified: Bool = false,
        candidatesOnly: Bool = false, inputsOnly: Bool = false,
        includeInput: (Action) throws -> Bool = { _ in true },
        reuse: OwnedReadinessReuse<Spec>? = nil, consuming: Bool = false, observingIdle: Bool = false,
        exhaustive: Bool = false, inspectedSites: [Int: Bool] = [:], assertion: OwnedAssertion? = nil,
        query: _AuthoredCursor.Query = .observation, enabled: ((_OwnedTurn?) -> Void)? = nil, services: ServiceCalls? = nil,
        fronts: LinkedSource<Spec>? = nil,
        reception: (Int, Front) -> Void = { _, _ in }, inspected: ((WireStorage.Role, Int, Bool) -> Void)? = nil,
        _ receive: (MachineOutcome<Self>) throws -> Bool
    ) throws {
        let inputOnly = inputsOnly || (selected.map(Self._isInput) == true)
        let offerInputs = inputs && (selected == nil || inputOnly)
        typealias Reuse = OwnedReadinessReuse<Spec>
        // The recorded site belongs to the outer roster. Nested rows already
        // have a local site and must let the outermost handler settle first.
        let replay = cursor?.replay
        if case .linked = row, !qualified { replay?.settlingOutputs() }
        let shared: Reuse? = reuse.flatMap { pending in
            guard cursor == nil, source == .roster else { return nil }
            return pending
        }
        defer {
            if consuming && selected == nil && inside == nil && inputs && !inputsOnly && !candidatesOnly,
               !observingIdle {
                shared?.discard()
            }
        }
        let reading = shared.map { OwnedSource(machine: self, order: .declared, observingIdle: observingIdle, turns: $0) }
        // Keep a consumer's failure outside the scope of authored evaluation.
        func visit(_ event: MachineOutcome<Self>) throws -> Bool {
            if case .linked = row, !qualified, case .step = event { try replay?.verifyRecordedAttempt(settled: true) }
            do { return try receive(event) } catch { throw EndOfRow.observer(error) }
        }
        func yield(_ event: MachineOutcome<Self>) throws {
            if try !visit(event) { throw EndOfRow.stop }
        }

        func outcomes<Root: _LinkedComposable>(_ root: Root, _ action: Action?, turn: _OwnedTurn? = nil, ordinal: Int = 0,
                                               operation: (inout Root, ChoiceScript, _AuthoredAssertions?) throws -> Bool) throws {
            let number = turn?.number
            if let enabled, let turn, let ready = inspectedSites[turn.number] {
                if ready { enabled(turn) }
                return
            }
            let key = turn.map(Reuse.Site.turn) ?? action.map { Reuse.Site.input($0, ordinal: ordinal) }
            let bind = services?.gateway != nil ? Root._bindServices : nil
            try replay?.beginRecordedAttempt()
            let script = replay ?? ChoiceScript(picker: enabled == nil ? cursor?.picker : nil,
                                                 single: enabled == nil && cursor?.requiresUniqueChoice == true,
                                                 refusals: cursor?.refusals ?? query.refusals,
                                                 reading: reading.map(_AuthoredEnabledness.Binding.owned),
                                                 multipleMatches: reuse?.multipleMatches ?? query.multipleMatches)
            var ready = false

            func observe() throws {
                if !ready { enabled?(turn) }
                if selected != nil { throw EndOfRow.stop }
            }

            func attempt() throws {
                if enabled == nil, let action { try yield(.attempt(action)) }
            }

            func deliver(_ next: Root, reply: TransitionEffectObservation?, taken: [HandlerInvocation]?) throws {
                guard let action else {
                    throw ModelCompositionError.invalidEvidence(owner: Spec.name, site: number, problem: .missingAction)
                }
                let observations = next._said.compactMap(Root._ownedObservation)
                precondition(observations.count == next._said.count, "Missing public output observation")
                let after = Self(owned: next, configuration: snapshot.settings)
                try replay?.verifyRecordedAttempt()
                var step = MachineStep<Self>(action: action, successor: after, inside: number,
                                             outputs: observations, reply: reply, choices: script)
                if number != nil { step.settleOwnerTurn(from: self) }
                if let taken {
                    step.binding = .live(script, .init(taken: taken, inside: number, outputs: observations, reply: reply,
                                               choice: script.recorded(inside: number)))
                }
                try yield(.step(step))
            }

            var prefix = Reuse.Prefix()
            if let shared, let key {
                if enabled != nil, let answer = try shared.sites.withLock({ entries -> Bool? in
                    switch entries[key] {
                    case .consumed(let result): return result
                    case .pending(var prior):
                        if let assertion, prior.failures.contains(where: assertion.matches) {
                            if !prior.reported.contains(assertion) {
                                prior.reported.append(assertion)
                                entries[key] = .pending(prior)
                            }
                            throw OwnedAssertion.Finding.failed
                        }
                        if prior.exhausted || (!exhaustive && !prior.successes.isEmpty) {
                            return !prior.successes.isEmpty
                        }
                        return nil
                    default: return nil
                    }
                }) {
                    if answer { try observe() }
                    return
                }
                // Move the prefix out before calling a consumer. A move
                // guard may itself ask raw enabledness of an earlier site.
                prefix = shared.sites.withLock { entries in
                    guard case .pending(let prior) = entries.removeValue(forKey: key) else { return .init() }
                    return prior
                }
            }
            let continuation = prefix.continuation
            prefix.continuation = nil
            if enabled != nil {
                ready = !prefix.successes.isEmpty
            } else if prefix.attempts > 0 {
                // Only the demanded prefix is retained. Release each
                // successful candidate as its ordered slot is consumed.
                var attempts = 0
                for index in prefix.successes.indices {
                    guard let hit = prefix.successes[index], let next = hit.value as? Root else {
                        throw ModelCompositionError.invalidEvidence(owner: Spec.name, site: number, problem: .invalidPrefix(slot: index))
                    }
                    prefix.successes[index] = nil
                    while attempts < hit.attempt {
                        try attempt()
                        attempts += 1
                    }
                    script.run.withLock { $0 = hit.run }
                    if !ready, let key { shared?.sites.withLock { $0[key] = .consumed(true) } }
                    ready = true
                    try deliver(next, reply: hit.reply, taken: hit.taken)
                }
                while attempts < prefix.attempts {
                    try attempt()
                    attempts += 1
                }
                if prefix.exhausted {
                    if !ready, let key { shared?.sites.withLock { $0[key] = .consumed(false) } }
                    return
                }
                prefix = .init(reported: prefix.reported)
            }
            // A suspended assertion can end on a rejected arm, after
            // the last published success or before the very first one.
            if let continuation { script.run.withLock { $0 = continuation } }
            let collecting = shared != nil && enabled != nil && key != nil
            if continuation == nil || script.advance() {
                repeat {
                    try attempt()
                    if collecting { prefix.attempts += 1 }
                    var next = root
                    try bind?(&next, services)
                    var reply: TransitionEffectObservation?
                    let taken: [HandlerInvocation]?
                    let took: Bool
                    do {
                        let (accepted, failure, handlers) = try _firstFailedAssert(resuming: cursor) { assertions in
                            if let action, turn == nil, Self._hasReply(action) {
                                guard let own = Spec._ownAction(action) else {
                                    throw ModelCompositionError.unsupportedInput(Spec.Model.self, action)
                                }
                                guard var model = next as? Spec.Model else {
                                    throw ModelCompositionError.typeMismatch("reply owner", Spec.Model.self, Root.self)
                                }
                                do {
                                    reply = try Spec.perform(own, on: &model, choices: script, assertions: assertions)
                                } catch let refusal as Refusal {
                                    script.refusals?.record(refusal.reason)
                                    return false
                                }
                                guard let result = model as? Root else {
                                    throw ModelCompositionError.typeMismatch("reply result", Root.self, Spec.Model.self)
                                }
                                guard reply != nil else {
                                    throw ModelCompositionError.invalidEvidence(owner: Spec.name, site: number, problem: .missingReply)
                                }
                                next = result
                                return true
                            }
                            return try operation(&next, script, assertions)
                        }
                        taken = handlers
                        if let failure {
                            // Remaining arms failing a reported assertion are
                            // refusals. An unrelated fault still stops the row.
                            if prefix.reported.contains(where: { $0.matches(failure) }) { continue }
                            guard let assertion, failure.owner == assertion.owner, let shared, let key else {
                                throw failure.failure
                            }
                            prefix.failures.append(failure)
                            if assertion.matches(failure) {
                                prefix.reported.append(assertion)
                                prefix.continuation = script.run.withLock { $0 }
                                shared.save(prefix, at: key)
                                throw OwnedAssertion.Finding.failed
                            }
                            continue
                        }
                        if script.ambiguous { throw GeneratedMachineError.ambiguousAction }
                        took = accepted
                    } catch let reason as NativeMachineEvaluationError where reason.isModelEvaluationFailure {
                        guard let action else { throw reason }
                        throw MachineActionEvaluationFailure(action: action, reason: reason)
                    }
                    guard took else { continue }
                    try bind?(&next, nil)
                    if enabled != nil {
                        if collecting {
                            let run = script.run.withLock { $0 }
                            prefix.successes.append(.init(attempt: prefix.attempts, value: next, reply: reply, run: run, taken: taken))
                        }
                        if !exhaustive {
                            if let shared, let key {
                                prefix.continuation = script.run.withLock { $0 }
                                shared.save(prefix, at: key)
                            }
                            try observe()
                            return
                        }
                        ready = true
                        continue
                    }
                    if !ready, let shared, let key { shared.sites.withLock { $0[key] = .consumed(true) } }
                    ready = true
                    try deliver(next, reply: reply, taken: taken)
                } while script.advance()
            }
            if let shared, let key {
                if collecting {
                    prefix.exhausted = true
                    shared.save(prefix, at: key)
                } else if !ready {
                    shared.sites.withLock { $0[key] = .consumed(false) }
                }
            }
            if ready, let enabled { enabled(turn) }
        }

        func apply<Root: _LinkedComposable>(_ root: Root, _ action: Action, ordinal: Int) throws {
            guard let input = action as? Root._Input else {
                throw ModelCompositionError.typeMismatch("input \(ordinal)", Root._Input.self, type(of: action))
            }
            try outcomes(root, action, ordinal: ordinal) { $0._apply(input, admitted: true, choices: $1, assertions: $2) }
        }

        func outside() throws {
            guard offerInputs, qualified || replay?.expectedSite == nil else { return }
            var ordinal = 0
            func offer(_ action: Action) throws {
                // Even equal input values can occupy different roster slots.
                defer { if shared != nil { ordinal += 1 } }
                guard selected == nil || selected == action, try includeInput(action) else { return }
                if candidatesOnly { try yield(.attempt(action)); return }
                switch row {
                case .value(let root):
                    try apply(root, action, ordinal: ordinal)
                case .linked(let models, let shape):
                    guard let own = Spec._ownAction(action) else {
                        throw ModelCompositionError.unsupportedInput(Spec.Model.self, action)
                    }
                    guard try admits(demand: Spec._sends(action), on: shape.wires, from: models) else {
                        cursor?.refusals?.record("A wire this step can send on is full")
                        return try yield(.capacityRejected(action))
                    }
                    try evaluating(action) {
                        var reply: TransitionEffectObservation?
                        try Spec.visitOwn(models, resuming: cursor ?? fronts?.choiceAttempt, services: services, {
                            reply = try Spec.perform(own, on: &$0, choices: $1, assertions: $2)
                        }) { event in
                            var result = event
                            if case .step(var step, let branch, let taken, let nested) = event {
                                step.reply = reply
                                result = .step(step, branch: branch, taken: taken, nested: nested)
                            }
                            try publish(result, from: models, on: shape.routes, as: action, site: nil,
                                        resuming: cursor, services: services, visit)
                        }
                    }
                }
            }
            if source != .roster {
                guard let selected else {
                    throw ModelCompositionError.invalidEvidence(owner: Spec.name, site: nil, problem: .missingAction)
                }
                if source == .external,
                   try !Spec._acceptsArguments(selected, on: snapshot._systemModelForStep(), refusals: cursor?.refusals) { return }
                return try offer(selected)
            }
            try Spec._visitOwnerInputs(snapshot._systemModelForStep(), pools: snapshot.settings.pools, offer)
        }

        func turns<Root: _LinkedComposable>(_ root: Root) throws {
            func offer(_ turn: Root._Turn) throws {
                guard let site = turn as? _OwnedTurn else {
                    throw ModelCompositionError.typeMismatch("owned turn", _OwnedTurn.self, type(of: turn))
                }
                // Idle is a question about the raw operation. Its role may
                // have no public action and live reads need no step report.
                if enabled != nil, selected == nil {
                    try outcomes(root, nil, turn: site) {
                        try $0._take(turn, includeStutters: true, services: nil, choices: $1, assertions: $2)
                    }
                    return
                }
                guard let action = Root._ownedAction(turn) as? Action else {
                    throw ModelCompositionError.unknownTurn(role: Spec.name, site: site.number)
                }
                guard inside == nil || inside == site.number, assertion?.selects(site) != false else { return }
                guard selected == nil || selected == action else { return }
                if candidatesOnly { try yield(.attempt(action)); return }
                if let replay, !qualified && replay.expectedSite != site.number { return }
                guard try room() else {
                    if root._turnIsCurrent(site) { try yield(.capacityRejected(action)) }
                    return
                }
                try outcomes(root, action, turn: site) {
                    try $0._take(turn, includeStutters: true, services: nil, choices: $1, assertions: $2)
                }
            }
            if let inside, selected == nil, enabled == nil, replay == nil,
               cursor?.picker?.selection == .trial, Root._fixedTurns == nil {
                let roster = TurnRoster(root, fixed: nil)
                try roster.visit(at: inside, picking: cursor?.picker) {
                    try offer($0)
                    return true
                }
            } else {
                try root._turns(offer)
            }
        }

        do {
            try outside()
            guard !inputOnly else { return }
            switch row {
            case .value(let root): try turns(root)
            case .linked(let models, let shape):
                if candidatesOnly {
                    for action in try insideCandidates(from: models, on: shape) { try yield(.attempt(action)) }
                    return
                }
                let source = consuming && replay == nil && services == nil ? fronts : nil
                let demand = source?.take(for: selected)
                if var prior = demand?.prior {
                    if try prior.consume(visit), demand?.requested == true {
                        source?.demand.withLock { state in
                            if let observed = state.prior { state.idle = .linked(observed.idle) }
                        }
                    }
                    return
                }
                var readiness = demand?.requested == true ? RowReadiness(models) : nil
                let inspection: ((WireStorage.Role, Int, Bool) -> Void)? = readiness == nil ? inspected : { role, site, successful in
                    readiness?.inspect(role, site, successful)
                }
                func take(_ site: Int) throws {
                    if inspectedSites[site] != nil { return }
                    try visitInside(site, from: models, on: shape, for: selected, room: room, resuming: cursor, services: services,
                                    fronts: fronts, inspected: inspection, reception: reception) { event in
                        readiness?.observe(event)
                        if let source, source.order == .sampled {
                            source.demand.withLock { $0.sample?.observe(event, at: site) }
                        }
                        return try visit(event)
                    }
                }
                if let inside { try take(inside) } else {
                    for site in 1..<(shape.layout.count + 1) where replay == nil || replay?.expectedSite == site {
                        try take(site)
                    }
                    if let readiness {
                        let idle = readiness.observed(models, on: shape).map { RowIdle.linked(.init(isIdle: $0, children: readiness.children)) }
                            ?? .incomplete(readiness.children) { snapshot, query in
                                guard let machine = snapshot as? Self else { throw ExplorationError.configurationMismatch }
                                let models = machine.models
                                let shape = machine.shape(for: models.members)
                                return try readiness.complete(models, on: shape, reading: query)
                            }
                        source?.demand.withLock { $0.idle = idle }
                    }
                }
            }
        } catch EndOfRow.stop {
            return
        } catch EndOfRow.observer(let error) {
            throw error
        }
    }
}

enum EndOfRow: Error {
    case stop
    case observer(any Error)
}

/// One observation of the root. Give each child only the enabled turns below
/// its role and copy ID. A silent enabled turn counts for idle.
@_documentation(visibility: internal)
public struct _OwnedReadiness: Sendable {
    let turns: [_OwnedTurn]

    public var isIdle: Bool {
        SystemScheduling.isIdle(length: [], enabled: turns.map(\.number), membersIdle: true)
    }

    public func observe<Member: _LinkedComposable>(_ child: inout Member, box: Int) where Member._Turn == _OwnedTurn {
        observe(&child, box: box, copy: nil)
    }

    private func observe<Member: _LinkedComposable>(_ child: inout Member, box: Int, copy: Int?)
    where Member._Turn == _OwnedTurn {
        let nested = turns.compactMap { turn in
            turn.box == box && turn.copy == copy ? turn.inner.first : nil
        }
        child._observeOwned(Self(turns: nested))
    }

    public func observeCopies<Member: _LinkedComposable>(_ copies: inout [MemberID<Member>: Member], box: Int)
    where Member._Turn == _OwnedTurn {
        for id in copies.keys {
            observe(&copies[id]!, box: box, copy: id.number)
        }
    }

    // Only holders have an isIdle observation.
    public func observe<Member>(_: inout Member, box _: Int) {}
    public func observeCopies<Member>(_: inout [MemberID<Member>: Member], box _: Int) {}
}

extension SystemSnapshot {
    /// Takes the step `action` and nothing more. Several outcomes take one at random, as `send(_:)` does; `send(_:)`
    /// also takes the inside steps after an input.
    public mutating func step(_ action: Action) throws {
        try step(action, picking: _applicationPicker())
    }

    /// Takes the step `action` as `step(_:)` does, with `generator` as the source of its random picks.
    public mutating func step(_ action: Action, using generator: inout some RandomNumberGenerator) throws {
        try step(action, picking: ChoicePicker(using: &generator))
    }

    /// Checking and replay require a unique outcome.
    public mutating func _step(_ action: Action) throws {
        try step(action, picking: nil)
    }

    private mutating func step(_ action: Action, picking picker: ChoicePicker?) throws {
        let step = try MachineRun<Self>.pick(using: picker) { trial, accept in
            try visitLive(action, inputOnly: false, resuming: .init(selecting: trial), accept)
        }
        guard let step else { throw GeneratedMachineError.noMatchingSuccessor(reason: RefusalReasons.unexplained) }
        self = step.successor
    }

    public func isEnabled(_ action: Action) throws -> Bool {
        var enabled = false
        // A live caller supplies a concrete ID. A bounded check still asks
        // whether this binding is in the check's declared roster.
        if snapshot.settings.pools.sizes.isEmpty, Self._isInput(action), !Self._systemCopyRoles.isEmpty {
            try visitLive(action, inputOnly: true, resuming: .readiness) { _ in
                enabled = true
                return false
            }
        } else {
            do {
                try visitBindings(row, selected: action, room: { true }, resuming: .readiness) { event in
                    guard case .step(let step) = event, step.visible else { return true }
                    enabled = true
                    return false
                }
            } catch let failure as MachineActionEvaluationFailure<Action> { throw failure.reason }
        }
        return enabled
    }

    func collection(for cursor: _AuthoredCursor?) throws -> (any CollectedEnabledness)? {
        guard let source = cursor?.collection else { return nil }
        try validateCollection(source)
        return source
    }

    func validateCollection(_ source: any CollectedEnabledness) throws {
        let stored: Self
        switch source {
        case let owner as OwnedSource<Spec>: stored = owner.machine
        case let network as LinkedSource<Spec>: stored = network.machine
        default: throw ExplorationError.configurationMismatch
        }
        guard stored == self, stored.hasSameConfiguration(as: self) else {
            throw ExplorationError.configurationMismatch
        }
    }

    public func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                              _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        let pending = try collection(for: cursor)
        let actual = pending == nil ? cursor : nil
        let consuming = actual == nil && (selected == nil || pending?.order == .sampled)
        let owner = consuming ? pending as? OwnedSource<Spec> : nil
        try visitBindings(row, selected: selected, room: { true }, resuming: actual, source: actual == nil ? .roster : .external,
                          reuse: owner?.turns, consuming: consuming, observingIdle: owner?.observingIdle == true,
                          fronts: consuming ? pending as? LinkedSource<Spec> : nil, visit)
    }

    func inputCandidates() throws -> [Action] { try candidates(inputsOnly: true) }

    public func actionCandidates() throws -> [Action] { try candidates(inputsOnly: false) }

    func insideCandidates(from models: SystemModels, on shape: Shape) throws -> [Action] {
        var result = shape.wires.map(\.delivery)
        if Spec._ownerTurnCount > 0 {
            try Spec.visitOwnerTurns(models._root(as: Spec.Model.self)) { _, action in result.append(action) }
        }
        let parts = models.members
        for (index, member) in Spec.members.enumerated() {
            result += try member.candidates(parts[index])
        }
        return result
    }

    func visitSite(_ number: Int, on row: Row, for selected: Action?, resuming cursor: _AuthoredCursor? = nil,
                   services: ServiceCalls?, room: () throws -> Bool = { true }, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        let pending = try collection(for: cursor)
        try visitBindings(row, selected: selected, room: room, inside: number, inputs: false,
                          resuming: pending == nil ? cursor : nil, qualified: true,
                          reuse: (pending as? OwnedSource<Spec>)?.turns, services: services,
                          fronts: pending as? LinkedSource<Spec>, visit)
    }
}
