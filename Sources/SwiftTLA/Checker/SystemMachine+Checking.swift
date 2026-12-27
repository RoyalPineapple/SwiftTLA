// The checker's view of a system: its initial states, its successors (the steps of SystemMachine.swift), its claims,
// its fairness and its reports. Built-in claims ask `SystemScheduling` too.

extension SystemMachine {
    @_documentation(visibility: internal)
    public static var _modelDeclarationName: String { Spec.name }
    @_documentation(visibility: internal)
    public static var _compilationIdentity: String { "system " + Spec.name }

    // MARK: Starting

    /// Every combination of the boxes' initial states for `configuration`, with every queue empty.
    public static func initialMachines(configuration: Spec.Configuration) throws -> [Self] {
        if let parent = SystemLinkReference.enclosing {
            try refuseOwnedOutputLoops()
            return try starts(configuration: configuration, pools: parent.pools)
        }
        return try initialMachines(configuration: configuration, copies: [:])
    }

    /// The check's bound on each of the model's dictionary members, by its path from this model: `kitchen.cooks` for
    /// the top model of the check, `cooks` for the kitchen itself. A running app's machine has none.
    public var copyBounds: [String: Int] {
        let sizes = snapshot.configuration.pools.sizes
        let bounds = Self._systemCopyRoles.compactMap { role in sizes[role.model].map { (role.role, $0) } }
        return Dictionary(bounds, uniquingKeysWith: { first, _ in first })
    }

    /// The starts of a check that bounds each dictionary member, by its path from the model: `["devices": 3]` takes
    /// every id parameter of the copies in `devices` over a pool of three ids, and `["kitchen.cooks": 2]` bounds the
    /// copies `cooks` held by the member `kitchen`. Every dictionary member at any depth needs one. Copies of one model
    /// share one pool of ids, so their bounds must be equal.
    public static func initialMachines(configuration: Spec.Configuration, copies bounds: [String: Int]) throws -> [Self] {
        try refuseOwnedOutputLoops()
        var pools = MemberIDPools()
        let roles = _systemCopyRoles
        for (path, count) in bounds.sorted(by: { $0.key < $1.key }) {
            let models = roles.filter { $0.role == path }.map(\.model)
            guard !models.isEmpty, count >= 0 else { throw SystemMachineError.copiesBound(path, roles.map(\.role)) }
            for model in models {
                if let other = pools.sizes[model], other != count {
                    throw SystemMachineError.copiesBoundsDiffer(path, roles.filter { $0.model == model }.map(\.role))
                }
                pools.sizes[model] = count
            }
            pools.bounds[path] = count
        }
        if let unbounded = roles.first(where: { bounds[$0.role] == nil }) {
            throw SystemMachineError.copiesUnbounded(unbounded.role)
        }
        return try starts(configuration: configuration, pools: pools)
    }

    private static func refuseOwnedOutputLoops() throws {
        do { try Spec.ownedOutputGraph.refuseLoops() } catch { throw SystemMachineError.ownedOutputsWithoutEnd(error.message) }
    }

    /// Every combination of the boxes' initial states. An application's machine has no pools: it takes any id it is sent.
    static func starts(configuration: Spec.Configuration, pools: MemberIDPools) throws -> [Self] {
        if let values = try ownedStarts(configuration: configuration, pools: pools) { return values }
        let required = Set(Spec._requirements)
        guard required == SystemLinkReference.supplied else { throw SystemMachineError.unresolvedLink(Spec.name) }
        let targets = required.union(Spec._links.map(\.role))
        let starts = try Spec.members.enumerated().map { index, member in
            let bindings = Spec._bindings.filter { $0.box == index }
            let names = Set(bindings.map(\.requirement))
            guard bindings.count == names.count, bindings.allSatisfy({ targets.contains($0.target) }) else {
                throw SystemMachineError.unresolvedLink(member.role)
            }
            let start = SystemLinkReference.Start(supplied: names, pools: pools)
            return try SystemLinkReference.$enclosing.withValue(start) { try member.initial(configuration) }
        }
        let sizes = starts.map(\.count)
        let queues = Array(repeating: [TransitionEffectObservation](), count: Spec.wires.filter { $0.bind == nil }.count)
        var carried = SystemConfiguration(value: configuration)
        carried.pools = pools
        var result: [Self] = []
        ChoiceEnumeration.forEachCombination(sizes: sizes) { taken in
            result.append(Self(members: zip(starts, taken).map { $0[$1] }, queues: queues, configuration: carried))
        }
        return result
    }

    /// Starts the model from one of its initial states, each equally likely when there are several.
    public static func makeMachine(configuration: Spec.Configuration) throws -> Self {
        var generator = SystemRandomNumberGenerator()
        return try makeMachine(configuration: configuration, using: &generator)
    }

    /// Starts the model from one of its initial states, each equally likely, drawn from `generator`.
    public static func makeMachine(configuration: Spec.Configuration,
                                   using generator: inout some RandomNumberGenerator) throws -> Self {
        try refuseOwnedOutputLoops()
        return try _randomNativeOutcome(starts(configuration: configuration, pools: MemberIDPools()),
                                        missing: .noInitialState, using: &generator)
    }

    /// Takes the step `action` and nothing more. Several outcomes take one at random, as `send(_:)` does; `send(_:)`
    /// also takes the inside steps after an input.
    public mutating func step(_ action: Action) throws {
        try _pickingChoices { try _step(action) }
    }

    /// Takes the step `action` as `step(_:)` does, with `generator` as the source of its random picks.
    public mutating func step(_ action: Action, using generator: inout some RandomNumberGenerator) throws {
        try _pickingChoices(using: &generator) { try _step(action) }
    }

    /// The step a check takes and a trace records: several outcomes take the pick of the run it is part of, and
    /// throw `ambiguousAction` in a check.
    public mutating func _step(_ action: Action) throws {
        let outcomes = try turnOutcomes(action, inputOnly: false)
        if outcomes.count > 1, let picker = ChoicePicker.picking {
            self = outcomes[picker.index(below: outcomes.count)].machine
        } else {
            self = try MachineRun<Self>.only(outcomes).machine
        }
    }

    public func isEnabled(_ action: Action) throws -> Bool {
        var context = CheckingContext(registers: CheckingRegisters())
        return try withSentIDs(action) { try !selectedSteps(for: action, checking: &context).isEmpty }
    }

    // MARK: Successors

    private struct Transition: Hashable {
        let action: Action
        let snapshot: SystemSnapshot
        let outputs: [TransitionEffectObservation]
        let inside: Int?
    }

    /// Visits each distinct transition once, of every action or of the selected ones. False from `visit` stops.
    private func visitSteps(_ steps: [Step],
                            checking context: inout CheckingContext<CheckingRegisters>,
                            _ visit: (Step) throws -> Bool) throws -> Bool {
        var seen: Set<Transition> = [], found = false
        for step in steps {
            let transition = Transition(action: step.action, snapshot: step.machine.snapshot, outputs: step.outputs, inside: step.inside)
            guard seen.insert(transition).inserted else { continue }
            context.linkedStepRecorder?(step.inside, step.outputs)
            found = true
            if try !visit(step) { return true }
        }
        return found
    }

    public func initialCheckingRegisters() throws -> CheckingRegisters { CheckingRegisters() }

    public func visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>,
                                _ visit: (Action, Self) throws -> Bool) throws -> Bool {
        try visitSteps(steps(checking: &context), checking: &context) { try visit($0.action, $0.machine) }
    }

    public func visitSuccessors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>,
                                _ visit: (Self) throws -> Bool) throws -> Bool {
        let selected = try selectedSteps(for: action, checking: &context)
        return try visitSteps(selected, checking: &context) { try visit($0.machine) }
    }

    func selectedSteps(for action: Action, checking context: inout CheckingContext<CheckingRegisters>) throws -> [Step] {
        if let root = snapshot.owned {
            let row = try ownedRow(root.value, selected: action)
            if let failure = row.failures[action] { throw failure }
            return row.steps
        }
        let inputs = try inputTurns().filter { $0.action == action }
        return try steps(checking: &context, inputs: inputs, forInput: !inputs.isEmpty) { candidate, reason in
            if candidate == action { throw reason }
        }.filter { $0.action == action }
    }

    /// The system scheduler already computes every enabled turn together.
    /// Index that row once, retaining candidate order, refused inputs and all
    /// distinct reply batches. Count each capacity rejection at its actual step.
    public func visitValidationOutcomes(
        checking context: inout CheckingContext<CheckingRegisters>,
        _ visit: (Action, Self) throws -> Bool,
        onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> Bool
    ) throws -> Bool {
        let candidates: [Action]
        let row: [Step]
        var failures: [Action: NativeMachineEvaluationError] = [:]
        if let root = snapshot.owned {
            let result = try ownedRow(root.value, includeStutters: true)
            candidates = result.candidates
            failures = result.failures
            row = result.steps
        } else {
            let inputs = try inputTurns()
            candidates = try inputs.map(\.action) + insideCandidates()
            guard !candidates.isEmpty else { return false }
            row = try steps(checking: &context, inputs: inputs) { action, reason in
                if failures[action] == nil { failures[action] = reason }
            }
        }
        let groups = Dictionary(grouping: row, by: \.action)
        return try visitValidationCandidates(candidates, visit, onEvaluationFailure: onEvaluationFailure) { action, yield in
            if let reason = failures[action] { throw reason }
            guard let selected = groups[action] else { return false }
            return try visitSteps(selected, checking: &context) { try yield($0.machine) }
        }
    }

    public func successors() throws -> [(action: Action, machine: Self)] {
        var context = CheckingContext(registers: CheckingRegisters())
        return try successors(checking: &context)
    }

    private func inputTurns() throws -> [SystemPassthrough<Spec>.Turn] {
        try withIDPools { try Spec.inputTurns(at: snapshot.members) }
    }

    func inputCandidates() throws -> [Action] {
        if let root = snapshot.owned {
            return try ownedRow(root.value, candidatesOnly: true, inputsOnly: true).candidates
        }
        return try withIDPools { try Spec.mapInputs(at: snapshot.members) { _, action in action } }
    }

    /// Each passed-through action, at each of the member's arguments, then each delivery, then the actions
    /// of each member's inside steps.
    public func actionCandidates() throws -> [Action] {
        if let root = snapshot.owned { return try ownedRow(root.value, candidatesOnly: true).candidates }
        return try inputCandidates() + insideCandidates()
    }

    private func insideCandidates() throws -> [Action] {
        var result: [Action] = []
        for wire in wires {
            result.append(wire.delivery)
        }
        for (index, member) in Spec.members.enumerated() {
            result += try member.candidates(snapshot.members[index])
        }
        return result
    }

    /// The model's input `action` as a message through a `@Linked` door names it: its public name and its values.
    public static func _systemFormalCall(for action: Action) throws -> FormalActionCall {
        for passthrough in Spec.passthroughs {
            if let arguments = try passthrough.input?.sentArguments(action) {
                return FormalActionCall(name: passthrough.name, arguments: arguments)
            }
        }
        throw LinkedDoorError.cannotSend(String(describing: Spec.Model.self))
    }

    /// The names of the arguments of the input `action`, as its member names them.
    public static func _systemFormalLabels(for action: Action) -> [String] {
        Spec.passthroughs.lazy.compactMap { $0.input?.sentLabels(action) }.first ?? []
    }

    public func formalCall(for action: Action) throws -> FormalActionCall {
        let members = Spec.members
        for wire in wires {
            let sender = wire.carried == nil ? members[wire.linkedMember].role : "self"
            if action == wire.delivery {
                return FormalActionCall(name: SystemFormalNames.deliveryStepName(from: sender, effect: wire.effect),
                                        arguments: wire.copyValue.map { [$0] } ?? [])
            }
        }
        for passthrough in Spec.passthroughs {
            if let arguments = try passthrough.input?.arguments(snapshot.members[passthrough.member], action) {
                return FormalActionCall(name: passthrough.name, arguments: arguments)
            }
        }
        for (index, member) in members.enumerated() {
            if let call = try member.formalCall(snapshot.members[index], action) { return call }
        }
        throw GeneratedMachineError.noMatchingSuccessor(reason: "No part of the model takes \(action)")
    }

    // MARK: Claims

    public static var invariantProperties: [Property] {
        var properties: [Property] = []
        for claim in Spec.claims {
            if case .invariant = claim.kind { properties.append(claim.property) }
        }
        properties += Spec.members.flatMap(\.invariantProperties)
        if let overfill = Spec.queueOverfill { properties.append(overfill) }
        if let unaccepted = Spec.unacceptedMessage { properties.append(unaccepted) }
        return properties
    }

    public static var reachabilityProperties: [Property] {
        var properties: [Property] = []
        for claim in Spec.claims {
            if case .reachable = claim.kind { properties.append(claim.property) }
        }
        return properties + Spec.members.flatMap(\.reachabilityProperties)
    }

    public static var refinementProperties: [Property] {
        Spec.claims.compactMap { claim in
            guard case .refinement = claim.kind else { return nil }
            return claim.property
        }
    }

    public static var formalPropertyNames: [Property: String] {
        var names: [Property: String] = [:]
        for claim in Spec.claims { names[claim.property] = claim.name }
        for member in Spec.members { names.merge(member.formalPropertyNames) { first, _ in first } }
        if let overfill = Spec.queueOverfill { names[overfill] = SystemFormalNames.overfillCheckName }
        if let unaccepted = Spec.unacceptedMessage { names[unaccepted] = SystemFormalNames.unacceptedCheckName }
        return names
    }

    /// A box's claim is shown as `role.name`, and a claim of a box of a box as `role.role.name`.
    public static var propertyDisplayNames: [Property: String] {
        var names = formalPropertyNames
        for member in Spec.members { names.merge(member.propertyDisplayNames) { _, display in display } }
        return names
    }

    public static var checksDeadlock: Bool { Spec.members.allSatisfy(\.checksDeadlock) }
    public static var hasProcess: Bool { Spec.members.contains(where: \.hasProcess) }
    @_documentation(visibility: internal)
    public var _hasUnfinishedProcess: Bool {
        get throws {
            if let root = snapshot.owned { return !root.value._finished }
            return try snapshot.members.contains { try $0.machines.contains { try $0._hasUnfinishedProcess } }
        }
    }

    /// The model's own claims are named by their properties; a member's claim by its role and its Swift name.
    public static var claimSwiftNames: [Property: String] {
        var names: [Property: String] = [:]
        for claim in Spec.claims {
            switch claim.kind {
            case .refinement(let name, _), .invariant(let name, _): names[claim.property] = name
            default: names[claim.property] = claim.name
            }
        }
        for member in Spec.members { names.merge(member.claimSwiftNames) { first, _ in first } }
        return names
    }

    /// The report's queue bound: the largest capacity of a wire, which bounds every queue. Nil without a wire.
    public static var wireQueueCapacity: Int? { capacities.max() }

    /// The author's struct at `snapshot`, as a claim reads it: each box at its state, the messages waiting on the
    /// model's own wires (`pendingDeliveries`) and whether the model is idle (`isIdle`).
    static func model(at snapshot: SystemSnapshot, exhaustive: Bool = true) throws -> Spec.Model {
        if let root = snapshot.owned {
            var value = root.value
            let readiness = try ownedReadiness(value, exhaustive: exhaustive)
            value._observeOwned(readiness)
            guard let model = value as? Spec.Model else { throw SystemMachineError.memberMismatch }
            return model
        }
        let idle = try SystemMachine(members: snapshot.members, queues: snapshot.queues,
            configuration: snapshot.configuration).isIdle
        return try Spec.load(SystemModels(members: snapshot.members, configuration: snapshot.configuration,
            queues: snapshot.queues, wires: wires(for: snapshot.members).map {
                ($0.linkedMember, $0.carried == nil, $0.copyValue)
            }, isIdle: idle))
    }

    public func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        var violated: [Property] = []
        var loaded: Spec.Model?
        func model() throws -> Spec.Model {
            if let loaded { return loaded }
            let model = try Self.model(at: snapshot)
            loaded = model
            return model
        }
        for claim in Spec.claims where checking.contains(claim.property) {
            if case .invariant(_, let holds) = claim.kind, try !holds(model()) { violated.append(claim.property) }
        }
        for (index, member) in Spec.members.enumerated() {
            violated += try member.violated(snapshot.members[index], checking, level)
        }
        if let overfill = Spec.queueOverfill, checking.contains(overfill),
           !SystemScheduling.withinCapacity(snapshot.queues.map(\.count), capacities: wires.map(\.capacity)) {
            violated.append(overfill)
        }
        if let unaccepted = Spec.unacceptedMessage, checking.contains(unaccepted), try refusesAFront() {
            violated.append(unaccepted)
        }
        return violated
    }

    public func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] {
        var matched: [Property] = []
        var loaded: Spec.Model?
        func model() throws -> Spec.Model {
            if let loaded { return loaded }
            let model = try Self.model(at: snapshot)
            loaded = model
            return model
        }
        for claim in Spec.claims where checking.contains(claim.property) {
            if case .reachable(let holds) = claim.kind, try holds(model()) { matched.append(claim.property) }
        }
        for (index, member) in Spec.members.enumerated() {
            matched += try member.reached(snapshot.members[index], checking)
        }
        return matched
    }

    /// A temporal claim of the system is read from the author's struct: its shape at this state, and the truth value of
    /// each of its leaves at each state the checker asks about, as a single model's machine reads one.
    public func temporalProperties(checking: Set<Property>)
        throws -> [Property: TemporalCondition<@Sendable (SystemSnapshot, SystemSnapshot) throws -> Bool>] {
        var result: [Property: TemporalCondition<@Sendable (SystemSnapshot, SystemSnapshot) throws -> Bool>] = [:]
        for claim in Spec.claims where checking.contains(claim.property) {
            switch claim.kind {
            case .temporal(let formula): result[claim.property] = try condition(formula)
            case .temporalPerId(let ids):
                result[claim.property] = .all(try ids(Self.model(at: snapshot)).map { try condition($0.formula) })
            case .invariant, .reachable, .refinement: continue
            }
        }
        for (index, member) in Spec.members.enumerated() {
            try result.merge(member.temporal(snapshot.members[index], checking, index)) { first, _ in first }
        }
        return result
    }

    private func condition(_ formula: @escaping @Sendable (Spec.Model) throws -> TemporalProperty)
        throws -> TemporalCondition<@Sendable (SystemSnapshot, SystemSnapshot) throws -> Bool> {
        let read: @Sendable (SystemSnapshot, SystemSnapshot) throws -> TemporalCondition<Bool> = { state, nextState in
            try _authoredTemporal(in: state, nextState: nextState) { try formula(Self.model(at: $0)) }
        }
        return _authoredTemporalCondition(try read(snapshot, snapshot), read)
    }

    public func temporalPropertyIds(checking: Set<Property>) throws -> [Property: [String]] {
        var result: [Property: [String]] = [:]
        for claim in Spec.claims where checking.contains(claim.property) {
            guard case .temporalPerId(let ids) = claim.kind else { continue }
            result[claim.property] = try ids(Self.model(at: snapshot)).map(\.id)
        }
        for (index, member) in Spec.members.enumerated() {
            try result.merge(member.temporalIds(snapshot.members[index], checking)) { first, _ in first }
        }
        return result
    }

    /// Each wire is weakly fair: a message its receiver can take is delivered.
    /// Each box keeps its own fairness: the wires of a box that is a system stay weakly fair, as `role.deliver_...`.
    public func fairnessConditions() throws -> [MachineFairnessCondition<SystemSnapshot, Action>] {
        let members = Spec.members
        let all = Spec.wires.flatMap { wire -> [SystemWire<Spec>] in
            guard let bind = wire.bind else { return [wire] }
            // The copies in one dictionary are the ids of their model's pool, whichever path bounded it.
            let role = members[wire.linkedMember].role
            let model = Self._systemCopyRoles.first { $0.role == role }?.model
            let count = model.flatMap { snapshot.configuration.pools.sizes[$0] } ?? 0
            return (0..<count).map { bind($0 + 1) }
        }
        var conditions: [MachineFairnessCondition<SystemSnapshot, Action>] = all.map { wire in
            let delivery = wire.delivery
            let name = SystemFormalNames.deliveryStepName(from: wire.senderRole(in: members), effect: wire.effect)
                + (wire.carried != nil ? wire.copyValue.map { "[\($0)]" } ?? "" : "")
            return (name: name, isStrong: false, matches: { $0 == delivery }, changes: nil)
        }
        for (index, member) in members.enumerated() {
            conditions += try withIDPools { try member.fairness(snapshot.members[index], index) }
        }
        return conditions
    }

    public func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {
        for claim in Spec.claims where checking.contains(claim.property) {
            if case .refinement(_, let check) = claim.kind {
                try check(self, visitor)
            }
        }
    }

    public func assumptionsHold() throws -> Bool { true }

    /// A state of the system is admitted when every box admits its own state.
    public func satisfiesStateConstraint() throws -> Bool {
        for (index, member) in Spec.members.enumerated() {
            if try !member.holdsConstraints(snapshot.members[index]) { return false }
        }
        return true
    }

    public func hasSameConfiguration(as other: Self) -> Bool { configuration == other.configuration }

    // MARK: Swaps

    /// The plugin's facts for the whole model when it recorded them: it read the model with its members, wires and
    /// claims together. Otherwise every member's facts together: a claim of the system's own then has no facts, so a
    /// check never swaps values for it, except the queue claims, which count messages and so are unchanged by any swap.
    public func _valueSymmetryFacts() throws -> ValueSymmetryModelFacts<Property> {
        let members = Spec.members
        // A caller's address on a queue names a member's role as text.
        let roles = Set(members.map(\.role))
        if let record = Spec._valueSymmetry {
            let facts = record.facts(properties: Self.formalPropertyNames, swiftNames: Self.claimSwiftNames,
                                     settings: try configuration.formalParameters())
            return .init(enums: facts.enums, texts: facts.texts?.union(roles))
        }
        let parts = try members.indices.map { try members[$0].valueSymmetry(snapshot.members[$0]) }
        let combined = ValueSymmetryModelFacts.combining(parts, texts: roles)
        let queueClaims = [Spec.queueOverfill, Spec.unacceptedMessage].compactMap { $0 }
        return .init(enums: combined.enums.map { facts in
            var claims = facts.claims
            for claim in queueClaims { claims[claim] = [] }
            return .init(cases: facts.cases, fixed: facts.fixed, claims: claims, choosesAmong: facts.choosesAmong,
                         isSymmetric: facts.isSymmetric, settings: facts.settings)
        }, texts: combined.texts)
    }

    // MARK: Reports

    /// Each box's fields under its role, and each queue as `_queue_role_effect`.
    public func formalProjection(of snapshot: SystemSnapshot) throws -> TLAStateProjection {
        try projection(of: snapshot, layout: .flat)
    }

    func projection(of snapshot: SystemSnapshot, layout: SystemProjection) throws -> TLAStateProjection {
        let members = Spec.members
        var entries: [TLAStateProjection.Entry] = []
        for (index, member) in members.enumerated() {
            entries += try member.projection(snapshot.members[index], layout)
        }
        let bound = Self.wires(for: snapshot.members)
        for (position, wire) in Spec.wires.enumerated() {
            let name = "_queue_" + wire.senderRole(in: members) + "_" + wire.effect
            guard let token = TLAStateProjection.Token(validating: name) else {
                throw TLAStateProjectionDiagnostic.invalidKey(path: name)
            }
            var copies: [TLAValue: TLAValue] = [:]
            var value = TLAValue.tuple([])
            for (index, queue) in bound.enumerated() where queue.declaration == position {
                let messages = TLAValue.tuple(try snapshot.queues[index].map { try $0.formalValue })
                if let id = queue.copyValue { copies[id] = messages } else { value = messages }
            }
            entries.append(.init(token: token, value: wire.bind == nil ? value : .function(copies)))
        }
        return try TLAStateProjection(validating: entries)
    }

    public func describeForReport(_ snapshot: SystemSnapshot) throws -> String {
        try Self.describe(snapshot, prefix: "").joined(separator: " · ")
    }

    /// Each box's fields under its role (`phone.state`), then the messages waiting on each wire, oldest first
    /// (`phone.pairRequest waiting`), as an empty list when none waits.
    public func describeFieldsForReport(_ snapshot: SystemSnapshot) throws -> [(name: String, value: String)] {
        let members = Spec.members
        var fields = try members.indices.flatMap { try members[$0].fields(snapshot.members[$0]) }
        for (position, wire) in Self.wires(for: snapshot.members).enumerated() {
            let name = wire.path(in: members) + (wire.carried == nil ? ".outputs" : ".inputs")
            let waiting = try snapshot.queues[position].map { try wire.message($0, in: members).text }
            fields.append((name: name + " waiting", value: "[" + waiting.joined(separator: ", ") + "]"))
        }
        return fields
    }

    /// Each box's state and each waiting queue, under its path from the top model: `prefix` is the path of this
    /// system, with its dot.
    static func describe(_ snapshot: SystemSnapshot, prefix: String) throws -> [String] {
        let members = Spec.members
        var parts = try members.indices.flatMap { try members[$0].describe(snapshot.members[$0], prefix) }
        for (position, wire) in wires(for: snapshot.members).enumerated() where !snapshot.queues[position].isEmpty {
            let messages = try snapshot.queues[position].map { try wire.message($0, in: members).text }
            parts.append(prefix + wire.path(in: members) + " waits: " + messages.joined(separator: ", "))
        }
        return parts
    }
}

extension SystemMachine where Spec.Configuration == EmptyModelConfiguration {
    /// Every combination of the boxes' initial states, with every queue empty.
    public static func initialMachines() throws -> [Self] { try initialMachines(configuration: EmptyModelConfiguration()) }

    /// The starts of a check that bounds each dictionary member: see `initialMachines(configuration:copies:)`.
    public static func initialMachines(copies bounds: [String: Int]) throws -> [Self] {
        try initialMachines(configuration: EmptyModelConfiguration(), copies: bounds)
    }

    public static func makeMachine() throws -> Self { try makeMachine(configuration: EmptyModelConfiguration()) }
}

/// A system without a Configuration starts as a member with nothing from the model holding it.
extension SystemMachine: _ConfiguredStarts {
    public typealias Configuration = Spec.Configuration
}

extension SystemMachine: UnconfiguredSystemMemberMachine where Spec.Configuration == EmptyModelConfiguration {}

/// A system as a member of a system. Its inputs are its passed-through actions, its effects its passed-through
/// effects, and its inside steps its deliveries and its members' inside steps (`_systemInsideStepCount`).
extension SystemMachine: SystemMemberMachine {
    @_documentation(visibility: internal)
    public func _reductionConfiguration() throws -> TLAStateProjection? { try configuration.formalParameters() }

    /// A system's public action and its door message use the same passthrough name.
    /// The underlying box can have a different name. Its outputs are never inputs.
    @_documentation(visibility: internal)
    public static var _inputNames: [String: String] {
        var names: [String: String] = [:]
        for entry in Spec.passthroughs where entry.input != nil { names[entry.name] = entry.name }
        return names
    }

    public typealias SystemModel = Spec.Model

    /// Whether a caller awaits an answer to `action`: an own action that returns a value, as its own machine says.
    public static func _hasReply(_ action: Action) -> Bool {
        Spec.passthroughs.contains { $0.input?.hasReply(action) == true }
    }

    public static var _takesMemberTurns: Bool { Spec._takesMemberTurns }

    public typealias SystemEffects = Spec.SystemEffects
    public typealias SystemActions = Spec.SystemActions

    /// A system's state holds no requests: the requests of its steps are their outputs.
    public func _systemStep() throws -> (member: Self, requests: [TransitionEffectObservation]) {
        (member: self, requests: [])
    }

    /// A message delivered to this system as a member, or a call from its holder: it does not wait for the system to be
    /// quiet, as a plain member takes a message between two of its process steps. Only the app's own input waits.
    public func _systemSteps(for action: Action) throws -> [(member: Self, requests: [TransitionEffectObservation])] {
        try turnOutcomes(action, inputOnly: true, quiet: false).map { (member: $0.machine, requests: $0.requests) }
    }

    /// The dictionary members at every depth, each by its path from this model (`kitchen.cooks`) and the model of its
    /// copies, which `#check` bounds.
    public static var _systemCopyRoles: [(role: String, model: ObjectIdentifier)] {
        Spec.members.flatMap(\.copyRoles)
    }

    public func _systemInsideSteps(_ number: Int, failed: (Action, NativeMachineEvaluationError) throws -> Void) throws
        -> [(action: Action, member: Self, requests: [TransitionEffectObservation])] {
        var context = CheckingContext(registers: CheckingRegisters())
        return try insideStep(number, checking: &context, failed: failed).map {
            (action: $0.action, member: $0.machine, requests: $0.outputs)
        }
    }

    public func _systemModel() throws -> Spec.Model {
        try Self.model(at: snapshot)
    }

    /// Only a claim reads `isIdle`. Probing it here would take the member's turns again and
    /// attribute a failed turn to whichever input loaded the holder.
    public func _systemModelForStep() throws -> Spec.Model {
        if let root = snapshot.owned {
            guard let model = root.value as? Spec.Model else { throw SystemMachineError.memberMismatch }
            return model
        }
        return try Spec.load(SystemModels(members: snapshot.members, configuration: snapshot.configuration))
    }

    /// Each box stored back from the struct; the queues stay. An own action of a model holding this one may change
    /// this model's state by calling one of this model's own actions.
    public func _systemStored(_ model: Spec.Model) throws -> Self {
        if snapshot.owned != nil {
            guard let value = model as? any _LinkedComposable else { throw SystemMachineError.memberMismatch }
            return Self(owned: value, configuration: snapshot.configuration)
        }
        let members = try Spec.store(model, into: SystemModels(members: snapshot.members, configuration: snapshot.configuration))
        return Self(members: members, queues: aligned(snapshot.queues, to: Self.wires(for: members)), configuration: snapshot.configuration)
    }

    /// Each box of the model is marked below `requester`, so that the model holding it can hand back a request made
    /// inside it (`_systemAbsorbing`).
    public static func _systemRequesting(_ model: Spec.Model, as requester: Int) -> Spec.Model {
        Spec.requesting(model, base: requester)
    }

    /// The requests made inside the model by an own action of the model holding it: each box's own request goes onto
    /// the model's queues as its own step would send it, and what the model passes out leaves it, as its outputs. A
    /// request made inside a member with members is that member's to take first.
    public func _systemAbsorbing(_ made: [(mark: Int, request: TransitionEffectObservation)]) throws
        -> [(member: Self, outputs: [TransitionEffectObservation])] {
        var results: [(member: Self, outputs: [TransitionEffectObservation])] = []
        for absorbed in try Spec.absorb(made, into: snapshot.members) {
            let step = SystemBoxStep(members: absorbed.members.enumerated().map { SystemBoxState(box: $0.offset, member: $0.element) },
                requests: absorbed.requests)
            for settled in try Spec.settled(step, from: snapshot.members, configuration: snapshot.configuration) {
                if let result = try routing(settled, onto: snapshot.queues) { results.append(result) }
            }
        }
        return results
    }

    public func _systemDescription(at path: String) throws -> [String] {
        try Self.describe(snapshot, prefix: path + ".")
    }
}

/// A report names flattened fields. The exported TLA+ instead declares one record per role
/// and a function from copy IDs to records for a family.
enum SystemProjection {
    case flat, exported, embedded

    func entry(_ role: String, value: TLAValue) throws -> TLAStateProjection.Entry {
        guard let token = TLAStateProjection.Token(validating: role) else {
            throw TLAStateProjectionDiagnostic.invalidKey(path: role)
        }
        return .init(token: token, value: value)
    }
}

extension StateMachine {
    package func exportedProjection(of snapshot: Snapshot) throws -> TLAStateProjection {
        if let system = self as? any ScheduledSystem, let state = snapshot as? SystemSnapshot {
            return try system.projection(of: state, layout: .exported)
        }
        return try formalProjection(of: snapshot)
    }
}

extension SystemMemberMachine {
    /// Keep a system's queues and nested records. Only the embedded own part
    /// uses the record spelling of a counter. Top-level projections keep the native layout.
    func exportedRecord() throws -> TLAValue {
        if let system = self as? any ScheduledSystem, let state = snapshot as? SystemSnapshot {
            return _LinkedFormal.record(try system.projection(of: state, layout: .embedded))
        }
        let member = try _systemModel() as? any _LinkedComposable
        return try embeddedFields(member?._linkedFormal)
    }

    func embeddedFields(_ linked: TLAValue? = nil) throws -> TLAValue {
        let position = Self._embeddedPosition
        let value = try linked ?? _LinkedFormal.record(formalProjection(of: snapshot),
            position: position?.field, locals: Self._embeddedLocals)
        guard let position, let label = position.constant else { return value }
        guard case .record(let record) = value, record.value(named: position.field) == nil else {
            throw SystemMachineError.memberMismatch
        }
        return .record(record.replacing(.string(label), for: position.field))
    }
}
