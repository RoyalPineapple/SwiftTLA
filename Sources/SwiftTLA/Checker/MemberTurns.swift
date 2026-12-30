/// A live trial draws one rank in the declared binding domain. A refusal or
/// a silent result advances to the next binding without constructing outcomes
/// for later siblings. Strict calls, exploration and replay keep declaration order.
func visitBindingsAtSite<Binding>(
    _ bindings: [Binding], picking picker: ChoicePicker?,
    matching belongs: (Binding) -> Bool, _ visit: (Binding) throws -> Bool
) rethrows {
    var start = 0
    if let picker, picker.selection == .trial {
        let count = bindings.count(where: belongs)
        if count > 1 {
            var rank = picker.index(below: count)
            for index in bindings.indices where belongs(bindings[index]) {
                if rank == 0 { start = index; break }
                rank -= 1
            }
        }
    }
    for binding in bindings[start...] where belongs(binding) {
        if try !visit(binding) { return }
    }
    for binding in bindings[..<start] where belongs(binding) {
        if try !visit(binding) { return }
    }
}

/// A member after one of its steps: its machine without the step's requests, and the requests.
struct SystemMemberStep: Sendable {
    let member: SystemMemberState
    let requests: [TransitionEffectObservation]
}

/// One box of a system after a step.
struct SystemBoxState: Sendable {
    let box: Int
    let member: SystemMemberState
}

/// One request of a step, with the box that made it.
struct SystemBoxRequest: Sendable {
    let box: Int
    let made: _AuthoredRequest
    var request: TransitionEffectObservation { made.output }
    var owner: ArraySlice<Int> { made.owner }
    var callerCopy: Int? { made.callerCopy }
}

/// What one step of a system does to its boxes: the boxes after it, and the requests they made, in order. A member's
/// step changes the member; a step of an own action changes the own part and the members it read or called.
struct SystemBoxStep: Sendable {
    /// The sender lends the running choice prefix until its final synchronous output settles.
    var choices: ChoiceScript?
    /// The whole driver commits with its accepted occurrence.
    var driver: (any PhysicalDriver)?
    var published: [TransitionEffectObservation] = []
    /// Commit a completion or its consumption together with the corresponding FIFO change.
    var acknowledged: LinkedLeases?
    /// Nil for a member-only change. The holder is never a member slot.
    var owner: NetworkOwner?
    var reply: TransitionEffectObservation?
    let members: [SystemBoxState]
    var requests: [SystemBoxRequest]

    init(members: [SystemBoxState], requests: [SystemBoxRequest]) {
        self.members = members
        self.requests = requests
    }

    /// The step `step` of the box at `box` alone.
    init(box: Int, _ step: SystemMemberStep) {
        members = [SystemBoxState(box: box, member: step.member)]
        requests = step.requests.map { SystemBoxRequest(box: box, made: _AuthoredRequest(output: $0)) }
    }
}

enum SystemBoxEvent: Sendable {
    case attempt, capacityRejected(ChoiceScript?)
    /// Provenance belongs to this occurrence, not the boxes that settlement routes.
    case step(SystemBoxStep, branch: NativeBranchYield? = nil,
              taken: [HandlerInvocation] = [], nested: [Int: TurnReceipt] = [:])
}

typealias SystemBoxVisitor = (SystemBoxEvent) throws -> Void

extension MachineStep {
    /// Local discovery and collection expose the same ordered batch to the holder.
    var memberRequests: [TransitionEffectObservation] {
        guard let reply else { return outputs }
        return outputs + [reply]
    }
}

/// Consume effects at the holder boundary once. An answer follows all emissions from the same binding.
extension MachineStep where M: SystemMemberMachine {
    func boxResult(_ box: Int, unbinding bind: (@Sendable (inout M, ServiceCalls?) throws -> Void)?,
                   replacing: (M, [TransitionEffectObservation]) -> SystemMemberStep) throws -> SystemBoxEvent {
        var stripped = try memberResult()
        try bind?(&stripped.member, nil)
        var step = SystemBoxStep(box: box, replacing(stripped.member, stripped.requests))
        step.choices = sender
        return .step(step, branch: branch, nested: receipt.map { [box: $0] } ?? [:])
    }

    func memberResult() throws -> (member: M, requests: [TransitionEffectObservation]) {
        (try successor._systemStep().member, memberRequests)
    }
}

/// One box of a system: lift a member turn into the holder's concrete site.
public struct SystemMember<Spec: SystemSpecification>: Sendable {
    private static func visitTurn<Child: SystemMemberMachine>(
        _ child: Child, site: (box: Int, copy: Int?, turn: Int, parent: LinkedSource<Spec>?),
        for selected: Child.Action?, resuming cursor: _AuthoredCursor?,
        services: ServiceCalls?, room: () throws -> Bool, as lift: (Child.Action) -> Spec.Action,
        replacing: (Child, [TransitionEffectObservation]) -> SystemMemberStep,
        _ visit: (Spec.Action, SystemBoxEvent) throws -> Void
    ) throws {
        do {
            let bind = try services?.binding(for: Child.self)
            var source = child
            try bind?(&source, services)
            func deliver(_ event: MachineOutcome<Child>) throws -> Bool {
                switch event {
                case .attempt(let name): try visit(lift(name), .attempt)
                case .capacityRejected(let name): try visit(lift(name), .capacityRejected(nil))
                case .step(let step):
                    try visit(lift(step.action), step.boxResult(site.box, unbinding: bind, replacing: replacing))
                }
                return true
            }
            let resumed: _AuthoredCursor?
            if cursor == nil, services == nil, let parent = site.parent, selected == nil || parent.order != .declared {
                resumed = try parent.member(source, box: site.box, copy: site.copy)?.cursor
            } else {
                resumed = cursor
            }
            try source._visitSystemInside(site.turn, for: selected, resuming: resumed, services: services, room: room, deliver)
        } catch let error as MachineActionEvaluationFailure<Child.Action> {
            throw MachineActionEvaluationFailure(action: lift(error.action), reason: error.reason)
        }
    }

    typealias TemporalPredicate = @Sendable (SystemSnapshot<Spec>, SystemSnapshot<Spec>) throws -> Bool

    struct Claims: Sendable {
        // Preserve the child's allCases indices. An action-site assertion
        // does not become an independently selectable state predicate.
        var properties: [Spec.Property?] = []
        var invariants: [Spec.Property] = []
        var goals: [Spec.Property] = []
        var formalNames: [Spec.Property: String] = [:]
        var displayNames: [Spec.Property: String] = [:]
        var swiftNames: [Spec.Property: String] = [:]
    }

    private static func memberClaims<M: SystemMemberMachine>(
        _: M.Type, role: String, property: (M.Property) -> Spec.Property
    ) -> (Claims, [Spec.Property: M.Property]) {
        let formal = M.formalPropertyNames, display = M.propertyDisplayNames, swift = M.claimSwiftNames
        var lifted = Claims()
        var claims: [Spec.Property: M.Property] = [:]
        for claim in M.Property.allCases {
            let name = formal[claim] ?? String(describing: claim)
            // A standalone action can be offered at every state. A member can
            // receive it only through the holder. Its assert runs at that call,
            // including writes earlier in the handler, never at an unrelated state.
            if swift[claim] == nil && CompilerAssertionName.isStep(name) {
                lifted.properties.append(nil)
                continue
            }
            let key = property(claim)
            lifted.properties.append(key)
            lifted.formalNames[key] = SystemFormalNames.stepName(role: role, label: name)
            lifted.displayNames[key] = role + "." + (display[claim] ?? name)
            if let source = swift[claim] { lifted.swiftNames[key] = role + "." + source }
            claims[key] = claim
        }
        for claim in M.invariantProperties {
            let key = property(claim)
            if claims[key] != nil { lifted.invariants.append(key) }
        }
        lifted.goals = M.reachabilityProperties.map(property)
        return (lifted, claims)
    }

    /// Claims on an enclosing holder borrow the matching child at each
    /// endpoint. A reduction already inspecting this child supplies its own row.
    private static func memberQuery<Child: SystemMemberMachine>(
        _ machine: Child, from previous: Child? = nil, box: Int, copy: Int?,
        action: @escaping @Sendable (Child.Action) -> Spec.Action, reading query: _AuthoredCursor.Query
    ) throws -> _AuthoredCursor.Query {
        func pending(_ child: Child, in owner: any CollectedEnabledness) throws -> PendingSource<Child>? {
            if let parent = owner as? OwnedSource<Spec> {
                return parent.member(child, box: box, copy: copy, action: action)
            }
            guard let parent = owner as? LinkedSource<Spec>,
                  let source = try parent.member(child, box: box, copy: copy) else { return nil }
            return copy == nil ? parent.sampledMember(source, box: box) : source
        }
        guard let binding = query.binding, let member = try pending(machine, in: binding.owner) else { return query }
        if let previous, case .move(let prior, _) = binding {
            return try member.query(from: pending(previous, in: prior))
        }
        return member.query
    }

    /// Rebind both endpoints of a delayed predicate to the exact member
    /// that supplied its values. During exploration the pending member owns
    /// the unfinished cursor instead of a sealed row.
    private static func temporalQuery<Child: SystemMemberMachine>(
        _ machine: Child, from previous: Child, box: Int, start: SystemSnapshot<Spec>, end: SystemSnapshot<Spec>,
        action: @escaping @Sendable (Child.Action) -> Spec.Action, reading query: _AuthoredCursor.Query
    ) throws -> _AuthoredCursor.Query {
        guard let binding = query.binding else { return query }
        let sameChild = previous.snapshot == machine.snapshot && previous.hasSameConfiguration(as: machine)
        guard let row = binding.owner as? CompletedRow<SystemSnapshot<Spec>> else {
            // A state reading made during admission receives a move query,
            // but both its values are the arrival. Never install that child
            // under the suspended source’s role.
            if binding.owner is LinkedSource<Spec> || binding.owner is OwnedSource<Spec> {
                try end.validateCollection(binding.owner)
                if !sameChild, case .move(let prior, _) = binding { try start.validateCollection(prior) }
            }
            return try memberQuery(machine, from: sameChild ? nil : previous, box: box, copy: nil, action: action, reading: query)
        }
        func project(_ parent: SystemSnapshot<Spec>, _ child: Child) throws -> CompletedRow<Child>.Endpoint {
            var matched = false
            guard let endpoint = row.endpoint(where: {
                guard $0 == parent else { return false }
                matched = true
                return $0.hasSameConfiguration(as: parent)
            }) else {
                if matched { throw ExplorationError.configurationMismatch }
                throw ReadinessError.missingRowEndpoint
            }
            var readiness = endpoint.readiness
            var pending: PendingSource<Child>?
            switch readiness {
            case .incomplete, .carried:
                if parent.owned == nil {
                    // Carry the same demand down each network boundary. A
                    // parent may have completed local sites in the meantime.
                    let network = try endpoint.network(for: parent)
                    if let observed = network.observation {
                        readiness = .linked(observed.idle)
                    } else {
                        readiness = network.completedIdle ?? readiness
                    }
                    pending = try network.member(child, box: box, copy: nil)
                }
            default: break
            }
            return try .init(child, readiness: parent.memberReadiness(readiness, at: box), parent: endpoint,
                             box: box, pending: pending, lift: action)
        }
        let source = try project(start, previous)
        let destination = try sameChild ? nil : project(end, machine)
        return .init(binding: .owned(CompletedRow<Child>(source: source, destination: destination)))
    }

    let role: String
    let checksDeadlock: Bool
    let hasProcess: Bool
    /// The formal name of each of the member's actions, by the name its author wrote.
    let inputNames: [String: String]
    let claims: Claims
    /// The member's starts, for the Configuration of the model holding it.
    let initial: @Sendable (Spec.Configuration, SystemLinkReference.Start, inout _FixedConfiguration?) throws -> [SystemMemberState]
    let recordedStart: @Sendable (Spec.Configuration, SystemLinkReference.Start, TLAStateProjection) throws -> SystemMemberState?
    let recordedAction: @Sendable (SystemMemberState, FormalActionCall) throws -> Spec.Action?
    let violated: @Sendable (SystemMemberState, Set<Spec.Property>, Int, Int, _AuthoredCursor.Query) throws -> [Spec.Property]
    let reached: @Sendable (SystemMemberState, Set<Spec.Property>, Int, _AuthoredCursor.Query) throws -> [Spec.Property]
    let holdsConstraints: @Sendable (SystemMemberState, Int, _AuthoredCursor.Query) throws -> Bool
    let stateConstraintNames: [String]
    let actionConstraintNames: [String]
    let allowsStep: (@Sendable (SystemMemberState, SystemMemberState, Int, _AuthoredCursor.Query) throws -> Bool)?
    let temporal: @Sendable (SystemMemberState, Set<Spec.Property>, Int) throws
        -> [Spec.Property: _TemporalBinding<SystemSnapshot<Spec>>]
    let fairness: @Sendable (Spec.Configuration, MemberIDPools, Int) throws -> [MachineFairnessCondition<SystemSnapshot<Spec>, Spec.Action>]
    let projection: @Sendable (SystemMemberState, SystemProjection) throws -> [TLAStateProjection.Entry]
    /// The member's parts of a report, under `prefix` (the path of the system from the top model, with its dot).
    let describe: @Sendable (SystemMemberState, String) throws -> [String]
    /// The member's fields for a report, each under the member's role: `phone.state`.
    let fields: @Sendable (SystemMemberState) throws -> [(name: String, value: String)]
    /// The number of the member's inside steps: the steps it takes with no outside input.
    var insideStepCount: Int { readInsideStepCount() }
    private let readInsideStepCount: @Sendable () -> Int
    /// The member's steps for its inside step `number`, each with the system's action for it.
    let inside: @Sendable (
        SystemMemberState, Int, Int, Spec.Action?, _AuthoredCursor?, ServiceCalls?, LinkedSource<Spec>?,
        () throws -> Bool, (Spec.Action, SystemBoxEvent) throws -> Void
    ) throws -> Void

    /// The system's actions for the member's actions that may be inside steps. None for a member without inside steps.
    let candidates: @Sendable (SystemMemberState) throws -> [Spec.Action]
    /// The call of the system's action that is an inside step of the member: the member's call under its role.
    let formalCall: @Sendable (SystemMemberState, Spec.Action) throws -> FormalActionCall?
    /// Whether the member is idle at its state.
    let idle: @Sendable (SystemMemberState, Int, _AuthoredCursor.Query) throws -> Bool
    /// Whether the member is a `@Linked`: it runs on its own, so its inside steps and the deliveries on the wires that
    /// touch it are in flight.
    let isLinked: Bool
    /// The member's own inside steps that the actors of its `@Linked` members take, one set for each, at any depth.
    var linkedRunners: [Set<Int>] { readLinkedRunners() }
    private let readLinkedRunners: @Sendable () -> [Set<Int>]
    /// The member's own inside steps that deliver its `@Linked` members' outputs to its `@Outputs` methods.
    var answerSteps: Set<Int> { readAnswerSteps() }
    private let readAnswerSteps: @Sendable () -> Set<Int>
    /// The authored copy ID is part of the selected action, independent of its position in the roster.
    let actionCopy: (@Sendable (Spec.Action) -> (number: Int, path: String)?)?
    var isCopies: Bool { actionCopy != nil }
    /// Whether the member's share of the system's steps and wires is the same in every state: no copies here or in
    /// any member it holds.
    let hasFixedShape: Bool
    let machineType: any SystemMemberMachine.Type
    var provider: (any LinkedProvider.Type)? { machineType as? any LinkedProvider.Type }
    /// A supplied port leaves its transport with the enclosing owner.
    var hasTransport: Bool { isLinked || provider?.hasTransport == true }
    /// The dictionary members inside the box, at any depth, by their path from the box (`role`, or `role.cooks` for
    /// copies held by the member) and the model of their copies.
    let copyRoles: [(role: String, model: ObjectIdentifier)]

    /// The box `role`: a dictionary of copies of the model whose machine is `Machine`, keyed by `MemberID`, which starts
    /// empty. Each live id contributes one block of process turns, in the same order as the stored copies.
    public init<Machine: UnconfiguredSystemMemberMachine>(
        copiesOf _: Machine.Type, role: String, linked: Bool,
        action: @escaping @Sendable (MemberID<Machine.SystemModel>, Machine.Action) -> Spec.Action,
        memberAction: @escaping @Sendable (Spec.Action) -> (MemberID<Machine.SystemModel>, Machine.Action)?,
        property: @escaping @Sendable (Machine.Property) -> Spec.Property
    ) {
        self.role = role
        checksDeadlock = Machine.checksDeadlock
        hasProcess = Machine.hasProcess
        inputNames = Machine._inputNames
        hasFixedShape = false
        machineType = Machine.self
        copyRoles = [(role: role, model: ObjectIdentifier(Machine.SystemModel.self))]
        isLinked = linked
        readInsideStepCount = { Machine._systemInsideStepCount }
        readLinkedRunners = { [] }
        readAnswerSteps = { [] }
        let memberClaims: [Spec.Property: Machine.Property]
        (claims, memberClaims) = Self.memberClaims(Machine.self, role: role, property: property)
        @Sendable func own(_ checking: Set<Spec.Property>) -> Set<Machine.Property> {
            Set(checking.compactMap { memberClaims[$0] })
        }
        @Sendable func reading(_ query: _AuthoredCursor.Query, for machine: Machine, box: Int, copy: Int,
                               from previous: Machine? = nil) throws -> _AuthoredCursor.Query {
            let id = MemberID<Machine.SystemModel>(number: copy)
            return try Self.memberQuery(machine, from: previous, box: box, copy: copy, action: { action(id, $0) }, reading: query)
        }
        /// A copy's name in a report: the member's role and the copy's id, `devices[Device1]`.
        @Sendable func path(_ number: Int) -> String {
            role + "[" + MemberID<Machine.SystemModel>(number: number).description + "]"
        }
        actionCopy = { selected in
            guard let (id, _) = memberAction(selected) else { return nil }
            return (id.number, path(id.number))
        }
        @Sendable func empty(_ binding: SystemLinkReference.Start) throws -> SystemMemberState {
            // Validate the type without creating a copy. Its stored defaults,
            // choices and possible faults belong to the action that inserts it.
            try Machine._requireOwnedCopyStart(role: role)
            guard binding.supplied == (Machine.self as? any LinkedProvider.Type)?.requiredLinks ?? [] else {
                throw ModelCompositionError.unresolvedLink(Machine._modelDeclarationName)
            }
            return SystemMemberState(copies: [])
        }
        initial = { _, binding, _ in [try empty(binding)] }
        recordedStart = { _, binding, saved in
            guard binding.pools.sizes[ObjectIdentifier(Machine.SystemModel.self)] != nil,
                  saved.entries.allSatisfy({ $0.value == .function([:]) }) else { return nil }
            return try empty(binding)
        }
        recordedAction = { state, call in
            // The first argument is the declared ID, not an index into the current sparse roster.
            let prefix = role + "_"
            guard call.name.hasPrefix(prefix), let key = call.arguments.first,
                  let id = MemberID<Machine.SystemModel>(formalValue: key), id.number > 0, id.tlaValue == key,
                  let machine = state.copies.first(where: { $0.number == id.number })?.machine as? Machine else { return nil }
            let local = FormalActionCall(name: String(call.name.dropFirst(prefix.count)), arguments: Array(call.arguments.dropFirst()))
            guard let turn = try machine._recordedAction(local), !Machine._isInput(turn),
                  try machine.formalCall(for: turn) == local else { return nil }
            return action(id, turn)
        }
        violated = { state, checking, level, box, query in
            let selected = own(checking)
            guard !selected.isEmpty else { return [] }
            var violated: Set<Machine.Property> = []
            for copy in try state.copies(as: Machine.self, role: role) {
                let demand = try reading(query, for: copy.machine, box: box, copy: copy.number)
                violated.formUnion(try copy.machine.violatedInvariants(checking: selected, atLevel: level, reading: demand))
            }
            return Machine.Property.allCases.filter(violated.contains).map(property)
        }
        reached = { state, checking, box, query in
            let selected = own(checking)
            guard !selected.isEmpty else { return [] }
            var reached: Set<Machine.Property> = []
            for copy in try state.copies(as: Machine.self, role: role) {
                let demand = try reading(query, for: copy.machine, box: box, copy: copy.number)
                reached.formUnion(try copy.machine.matchedReachabilityProperties(checking: selected, reading: demand))
            }
            return Machine.Property.allCases.filter(reached.contains).map(property)
        }
        stateConstraintNames = Machine.stateConstraintNames.map { SystemFormalNames.stepName(role: role, label: $0) }
        actionConstraintNames = Machine.actionConstraintNames.map { SystemFormalNames.stepName(role: role, label: $0) }
        if Machine.hasActionConstraint {
            allowsStep = { before, after, box, query in
                // The two rosters are sorted by ID. Only a surviving copy has a pair of endpoints.
                var next = 0
                for old in before.copies {
                    while next < after.copies.count && after.copies[next].number < old.number { next += 1 }
                    guard next < after.copies.count else { break }
                    guard old.number == after.copies[next].number else { continue }
                    guard let source = old.machine as? Machine else {
                        throw ModelCompositionError.typeMismatch("\(path(old.number)) before", Machine.self, type(of: old.machine))
                    }
                    guard let target = after.copies[next].machine as? Machine else {
                        throw ModelCompositionError.typeMismatch("\(path(old.number)) after", Machine.self, type(of: after.copies[next].machine))
                    }
                    let demand = try reading(query, for: target, box: box, copy: old.number, from: source)
                    if try !source.satisfiesActionConstraint(to: target, reading: demand) { return false }
                    next += 1
                }
                return true
            }
        } else {
            allowsStep = nil
        }
        holdsConstraints = { state, box, query in
            try state.copies(as: Machine.self, role: role).allSatisfy { copy in
                try copy.machine.satisfiesStateConstraint(reading: reading(query, for: copy.machine, box: box, copy: copy.number))
            }
        }
        temporal = { _, checking, _ in
            let selected = own(checking)
            // Classify the checked declaration without binding predicates to
            // an invented copy. Move and temporal claims still require IDs.
            guard selected.isEmpty || selected.isSubset(of:
                Machine.invariantProperties + Machine.reachabilityProperties + Machine.refinementProperties) else {
                throw ModelCompositionError.copiesNotBuilt(role, "temporal claims of copies")
            }
            return [:]
        }
        // A fair turn of one copy does not discharge another copy's obligation.
        fairness = { _, pools, index in
            guard Machine._systemInsideStepCount > 0 else { return [] }
            let conditions = try Machine._memberFairness(configuration: EmptyModelConfiguration(), pools: pools)
            return pools.ids(of: MemberID<Machine.SystemModel>.self).flatMap { id in
                conditions.map { condition -> MachineFairnessCondition<SystemSnapshot<Spec>, Spec.Action> in
                    let matches = condition.matches
                    // Without a projection of its own, a step makes progress when it changes any variable of the
                    // system, as the export's WF_vars says: its queues and the other members count too.
                    let changes = condition.changes.map { projected -> @Sendable (SystemSnapshot<Spec>, SystemSnapshot<Spec>) throws -> Bool in
                        { before, after in
                            guard let first = before.members[index].copies.first(where: { $0.number == id.number })?.machine as? Machine
                            else { return false }
                            // An owned handler can remove its sender in the same turn.
                            guard let last = after.members[index].copies.first(where: { $0.number == id.number })?.machine as? Machine
                            else { return true }
                            return try projected(first.snapshot, last.snapshot)
                        }
                    }
                    return (name: path(id.number) + "." + condition.name, isStrong: condition.isStrong, matches: {
                        guard let (copy, turn) = memberAction($0) else { return false }
                        return copy == id && matches(turn)
                    }, changes: changes)
                }
            }
        }
        projection = { state, layout in
            let copies = try state.copies(as: Machine.self, role: role)
            if layout != .flat {
                var values: [TLAValue: TLAValue] = [:]
                for copy in copies {
                    let key = MemberID<Machine.SystemModel>(number: copy.number).tlaValue
                    values[key] = try copy.machine.exportedRecord()
                }
                return [try layout.entry(role, value: .function(values))]
            }
            if copies.isEmpty {
                return try Machine._formalFieldNames.map { field in
                    try layout.entry(SystemFormalNames.variableName(role: role, field: field), value: .function([:]))
                }
            }
            var fields: [TLAStateProjection.Token: [TLAValue: TLAValue]] = [:]
            for copy in copies {
                let key = MemberID<Machine.SystemModel>(number: copy.number).tlaValue
                for entry in try copy.machine.formalProjection(of: copy.machine.snapshot).entries {
                    fields[entry.token, default: [:]][key] = entry.value
                }
            }
            return try fields.map { token, values in
                let name = SystemFormalNames.variableName(role: role, field: token.description)
                return try layout.entry(name, value: .function(values))
            }
        }
        describe = { state, prefix in
            let copies = try state.copies(as: Machine.self, role: role)
            guard !copies.isEmpty else { return [prefix + role + ": [:]"] }
            return try copies.flatMap { try $0.machine._systemDescription(at: prefix + path($0.number)) }
        }
        fields = { state in
            try state.copies(as: Machine.self, role: role).flatMap { copy in
                try copy.machine.describeFieldsForReport(copy.machine.snapshot).map {
                    (name: path(copy.number) + "." + $0.name, value: $0.value)
                }
            }
        }
        inside = { state, box, number, selected, cursor, services, parent, room, visit in
            let count = Machine._systemInsideStepCount
            guard count > 0, number > 0 else { return }
            let index = (number - 1) / count
            guard state.copies.indices.contains(index), let machine = state.copies[index].machine as? Machine else { return }
            let id = MemberID<Machine.SystemModel>(number: state.copies[index].number)
            let turn = selected.flatMap(memberAction)
            guard selected == nil || turn?.0 == id else { return }
            try Self.visitTurn(machine, site: (box, id.number, (number - 1) % count + 1, parent),
                                  for: turn?.1, resuming: cursor,
                                  services: services, room: room, as: { action(id, $0) },
                                  replacing: { state.replacing(index, with: $0, requests: $1) }, visit)
        }
        candidates = { state in
            guard Machine._systemInsideStepCount > 0 else { return [] }
            return try state.copies(as: Machine.self, role: role).flatMap { copy in
                try copy.machine.actionCandidates().map { action(MemberID(number: copy.number), $0) }
            }
        }
        formalCall = { state, selected in
            guard let (id, turn) = memberAction(selected),
                  let machine = state.copies.first(where: { $0.number == id.number })?.machine as? Machine else { return nil }
            let call = try machine.formalCall(for: turn)
            return FormalActionCall(name: SystemFormalNames.stepName(role: role, label: call.name),
                                    arguments: [id.tlaValue] + call.arguments)
        }
        idle = { state, box, query in
            try state.copies(as: Machine.self, role: role).allSatisfy { copy in
                try copy.machine.isIdle(reading: reading(query, for: copy.machine, box: box, copy: copy.number))
            }
        }
        // A copy may have a link supplied by the holder. A sparse dictionary
        // is keyed by the stable MemberID, never by its iteration position.
    }

    /// The box `role` whose machine is `Machine`. `action` and `memberAction` name the box's inside steps in the system
    /// (the case of the system's `Action`) and take them back; `property` names the box's claims in the system (the
    /// case of the system's `Property`). Member inputs never become outside actions.
    public init<Machine: UnconfiguredSystemMemberMachine>(
        _: Machine.Type, role: String, linked: Bool = false,
        action: @escaping @Sendable (Machine.Action) -> Spec.Action,
        memberAction: @escaping @Sendable (Spec.Action) -> Machine.Action?,
        property: @escaping @Sendable (Machine.Property) -> Spec.Property
    ) {
        self.init(Machine.self, role: role, configuration: { _ in EmptyModelConfiguration() }, starts: { _, binding, checking in
            try Machine._memberStarts(binding: binding, checking: &checking)
        }, linked: linked, action: action, memberAction: memberAction, property: property)
    }

    /// The box `role` of a member with a Configuration: `configuration` builds it from the Configuration of the model
    /// holding it, as that model's init builds the member.
    public init<Machine: SystemMemberMachine & _ConfiguredStarts>(
        _: Machine.Type, role: String,
        configuration: @escaping @Sendable (Spec.Configuration) throws -> Machine.Configuration, linked: Bool = false,
        action: @escaping @Sendable (Machine.Action) -> Spec.Action,
        memberAction: @escaping @Sendable (Spec.Action) -> Machine.Action?,
        property: @escaping @Sendable (Machine.Property) -> Spec.Property
    ) {
        self.init(Machine.self, role: role, configuration: configuration, starts: { settings, binding, checking in
                try Machine._memberStarts(configuration: settings, binding: binding, checking: &checking)
            },
            linked: linked, action: action, memberAction: memberAction, property: property)
    }

    private init<Machine: SystemMemberMachine>(
        _: Machine.Type, role: String,
        configuration: @escaping @Sendable (Spec.Configuration) throws -> Machine.Configuration,
        starts: @escaping @Sendable (Machine.Configuration, SystemLinkReference.Start, inout _FixedConfiguration?) throws -> [Machine], linked: Bool,
        action: @escaping @Sendable (Machine.Action) -> Spec.Action,
        memberAction: @escaping @Sendable (Spec.Action) -> Machine.Action?,
        property: @escaping @Sendable (Machine.Property) -> Spec.Property
    ) {
        self.role = role
        checksDeadlock = Machine.checksDeadlock
        hasProcess = Machine.hasProcess
        inputNames = Machine._inputNames
        readInsideStepCount = { Machine._systemInsideStepCount }
        isLinked = linked
        actionCopy = nil
        hasFixedShape = (Machine.self as? any ScheduledSystem.Type)?.hasFixedShape ?? true
        machineType = Machine.self
        // Named by their path from this box: `kitchen.cooks` for the copies `cooks` of the member `kitchen`.
        copyRoles = Machine._systemCopyRoles.map { (role: role + "." + $0.role, model: $0.model) }
        readLinkedRunners = { Machine._systemLinkedRunners }
        readAnswerSteps = { Machine._systemAnswerSteps }
        let memberClaims: [Spec.Property: Machine.Property]
        (claims, memberClaims) = Self.memberClaims(Machine.self, role: role, property: property)
        @Sendable func own(_ checking: Set<Spec.Property>) -> Set<Machine.Property> {
            Set(checking.compactMap { memberClaims[$0] })
        }
        recordedStart = { settings, binding, saved in
            guard let start = try Machine._recordedMember(saved, configuration: configuration(settings), binding: binding),
                  try start.formalProjection(of: start.snapshot) == saved else { return nil }
            return try SystemMemberState(start._systemStep().member)
        }
        recordedAction = { state, call in
            let prefix = role + "_"
            guard call.name.hasPrefix(prefix) else { return nil }
            let local = FormalActionCall(name: String(call.name.dropFirst(prefix.count)), arguments: call.arguments)
            let machine = try state.machine(as: Machine.self, role: role)
            guard let turn = try machine._recordedAction(local), !Machine._isInput(turn),
                  try machine.formalCall(for: turn) == local else { return nil }
            return action(turn)
        }
        initial = { settings, binding, checking in
            let alternatives = try starts(configuration(settings), binding, &checking)
            try checking?.checkLeaf(alternatives)
            return try alternatives.map { SystemMemberState(try $0._systemStep().member) }
        }
        violated = { state, checking, level, box, query in
            let selected = own(checking)
            guard !selected.isEmpty else { return [] }
            let machine = try state.machine(as: Machine.self, role: role)
            let demand = try Self.memberQuery(machine, box: box, copy: nil, action: action, reading: query)
            return try machine.violatedInvariants(checking: selected, atLevel: level, reading: demand).map(property)
        }
        reached = { state, checking, box, query in
            let selected = own(checking)
            guard !selected.isEmpty else { return [] }
            let machine = try state.machine(as: Machine.self, role: role)
            let demand = try Self.memberQuery(machine, box: box, copy: nil, action: action, reading: query)
            return try machine.matchedReachabilityProperties(checking: selected, reading: demand).map(property)
        }
        stateConstraintNames = Machine.stateConstraintNames.map { SystemFormalNames.stepName(role: role, label: $0) }
        actionConstraintNames = Machine.actionConstraintNames.map { SystemFormalNames.stepName(role: role, label: $0) }
        if Machine.hasActionConstraint {
            allowsStep = { before, after, box, query in
                let source = try before.machine(as: Machine.self, role: role)
                let target = try after.machine(as: Machine.self, role: role)
                let demand = try Self.memberQuery(target, from: source, box: box, copy: nil, action: action, reading: query)
                return try source.satisfiesActionConstraint(to: target, reading: demand)
            }
        } else {
            allowsStep = nil
        }
        holdsConstraints = { state, box, query in
            let machine = try state.machine(as: Machine.self, role: role)
            let demand = try Self.memberQuery(machine, box: box, copy: nil, action: action, reading: query)
            return try machine.satisfiesStateConstraint(reading: demand)
        }
        temporal = { state, checking, index in
            let selected = own(checking)
            guard !selected.isEmpty else { return [:] }
            var result: [Spec.Property: _TemporalBinding<SystemSnapshot<Spec>>] = [:]
            for (claim, binding) in try state.machine(as: Machine.self, role: role)._temporalBindings(checking: selected) {
                let projected = binding.condition.map { leaf -> _TemporalPredicate<SystemSnapshot<Spec>> in
                    leaf.project { start, end, query in
                        let before = try start.members[index].machine(as: Machine.self, role: role)
                        let after = try end.members[index].machine(as: Machine.self, role: role)
                        let reading = try Self.temporalQuery(after, from: before, box: index, start: start, end: end,
                                                             action: action, reading: query)
                        return (before.snapshot, after.snapshot, reading)
                    }
                }
                result[property(claim)] = (projected, binding.ids)
            }
            return result
        }
        fairness = { settings, pools, index in
            typealias Condition = MachineFairnessCondition<SystemSnapshot<Spec>, Spec.Action>
            return try Machine._memberFairness(configuration: configuration(settings), pools: pools).map { condition -> Condition in
                let matches = condition.matches
                // Without a projection of its own, a step makes progress when it changes any variable of the system,
                // as the export's WF_vars says: an owned member or a queued output counts as well as this member.
                let changes = condition.changes.map { projected -> TemporalPredicate in
                    { current, next in
                        try projected(current.members[index].machine(as: Machine.self, role: role).snapshot,
                            next.members[index].machine(as: Machine.self, role: role).snapshot)
                    }
                }
                return (name: role + "." + condition.name, isStrong: condition.isStrong,
                    matches: { memberAction($0).map(matches) ?? false }, changes: changes)
            }
        }
        projection = { state, layout in
            let machine = try state.machine(as: Machine.self, role: role)
            if layout != .flat {
                return [try layout.entry(role, value: machine.exportedRecord())]
            }
            return try machine.formalProjection(of: machine.snapshot).entries.map { entry in
                let name = SystemFormalNames.variableName(role: role, field: entry.token.description)
                guard let token = TLAStateProjection.Token(validating: name) else {
                    throw TLAStateProjectionDiagnostic.invalidKey(path: name)
                }
                return TLAStateProjection.Entry(token: token, value: entry.value)
            }
        }
        describe = { state, prefix in
            try state.machine(as: Machine.self, role: role)._systemDescription(at: prefix + role)
        }
        fields = { state in
            let machine = try state.machine(as: Machine.self, role: role)
            return try machine.describeFieldsForReport(machine.snapshot).map { (name: role + "." + $0.name, value: $0.value) }
        }
        inside = { state, box, number, selected, cursor, services, parent, room, visit in
            let turn = selected.flatMap(memberAction)
            guard selected == nil || turn != nil else { return }
            let machine = try state.machine(as: Machine.self, role: role)
            try Self.visitTurn(machine, site: (box, nil, number, parent), for: turn, resuming: cursor,
                                  services: services, room: room, as: action, replacing: {
                SystemMemberStep(member: SystemMemberState($0), requests: $1)
            }, visit)
        }
        candidates = { state in
            guard Machine._systemInsideStepCount > 0 || !Machine._systemCopyRoles.isEmpty else { return [] }
            return try state.machine(as: Machine.self, role: role).actionCandidates().map(action)
        }
        formalCall = { state, selected in
            guard let candidate = memberAction(selected) else { return nil }
            let call = try state.machine(as: Machine.self, role: role).formalCall(for: candidate)
            return FormalActionCall(name: SystemFormalNames.stepName(role: role, label: call.name), arguments: call.arguments)
        }
        idle = { state, box, query in
            let machine = try state.machine(as: Machine.self, role: role)
            let demand = try Self.memberQuery(machine, box: box, copy: nil, action: action, reading: query)
            return try machine.isIdle(reading: demand)
        }
    }
}
