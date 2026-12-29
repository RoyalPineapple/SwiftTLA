// The plumbing that lets one `SystemMachine` hold members of different types: each member's generated machine behind
// an existential, the wires between them, its passthroughs, the system's claims, and what `@TLAModel` writes for a
// system. Nothing here decides a step of the system; `SystemMachine.swift` takes the steps as the engine model
// `SystemScheduling` decides.
//
// See Documentation/CheckingMachinesTogether.md.

/// A model that a system can hold as a member: a model of `@Action` steps, a model with a `@Process`, or a wired model.
/// `@TLAModel` gives the conformance to every such model. A wiring line names a member's actions and effects through it.
public protocol SystemMemberModel: CheckableModel where _SwiftTLACheckerSubject: SystemMemberMachine {}

/// The machine of a member of a system. A member has inputs (its actions, which the system passes through or wires
/// to), effects (its requests, which the system wires, passes through or ignores) and inside steps: the steps it takes
/// with no outside input. A model of `@Action` steps has no inside step; `@TLAModel` gives it the conformance and the
/// defaults below give it the rest. A model with a `@Process` has one inside step for each turn of its process, which
/// its generated machine declares. A wired model (`SystemMachine`) has its deliveries and its members' inside steps.
public protocol SystemMemberMachine: StateMachine {
    /// The first fixed predicate that requires an actual generated leaf value, if any.
    @_documentation(visibility: internal)
    static var _firstFixedAssumption: String? { get }
    /// The model's effect family, as `@Outputs` writes it, `NoWiredEffects`, or a wired model's passed-through
    /// effects. A wire names its effects here.
    associatedtype SystemEffects: WiredEffects
    /// The model's actions, as a model holding it names them: an instance member for each action (`SystemAction`, or a
    /// `SystemActionCall` for an action with arguments) and a static member of its own type for each action with
    /// arguments, which a `Passthrough` line names.
    associatedtype SystemActions
    /// The number of the member's inside steps, numbered from 1.
    @_documentation(visibility: internal)
    static var _systemInsideStepCount: Int { get }
    /// The action `action` as a wire's delivery names it: its formal name and values.
    @_documentation(visibility: internal)
    static func _systemFormalCall(for action: Action) throws -> FormalActionCall
    /// Field names in the same order as the arguments of the formal call.
    @_documentation(visibility: internal)
    static func _systemFormalLabels(for action: Action) -> [String]
    /// Generated identities and typed bindings for reusable checker evidence.
    /// A machine without the complete binding is always checked locally.
    @_documentation(visibility: internal)
    static var _compiledSwiftDigest: String? { get }
    @_documentation(visibility: internal)
    static var _inputNames: [String: String] { get }
    /// A single process in an embedded record. Only a proved endless single-site loop has a constant counter.
    @_documentation(visibility: internal)
    static var _embeddedPosition: (field: String, constant: String?)? { get }
    /// The saved fields by storage name. True if the member keeps a sequence of zero or one values.
    @_documentation(visibility: internal)
    static var _embeddedLocals: [String: Bool] { get }
    @_documentation(visibility: internal)
    func _reductionConfiguration() throws -> TLAStateProjection?
    @_documentation(visibility: internal)
    func _restoringReductionState(_ state: TLAStateProjection) throws -> Self?
    static var _hasReplies: Bool { get }
    static func _hasReply(_ action: Action) -> Bool
    /// The machine after a step without the requests the step made, and those requests, in order.
    @_documentation(visibility: internal)
    func _systemStep() throws -> (member: Self, requests: [TransitionEffectObservation])
    /// Deliveries bypass the app's quiet guard. Inside sites use the holder's selected binding.
    @_documentation(visibility: internal)
    func _visitSystemInput(_ action: Action, services: ServiceCalls?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws
    @_documentation(visibility: internal)
    func _visitSystemInside(_ number: Int, for selected: Action?, services: ServiceCalls?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws
    /// The author's struct at this state, for the claims of a system.
    @_documentation(visibility: internal)
    func _systemModel() throws -> SystemModel
    /// The author's struct for a step. Loading a member here must not evaluate the member's other turns.
    @_documentation(visibility: internal)
    func _systemModelForStep() throws -> SystemModel
    /// A delivered input must reserve the receiver's own outgoing links before the driver runs it.
    @_documentation(visibility: internal)
    func _systemModelForDelivery(_ action: Action) throws -> SystemModel?
    /// The machine at the state that `model` holds, without requests. What the struct does not hold, such as the
    /// queues of a wired model, stays as it is here. A step of an own action of a model holding this one stores the
    /// member back this way.
    @_documentation(visibility: internal)
    func _systemStored(_ model: SystemModel) throws -> Self
    /// Reconstructs a report view from a complete value, with no machine template.
    static func _ownedProjection(_ model: SystemModel) throws -> Self
    /// Bind supplied links to an existing dictionary caller during model materialization.
    @_documentation(visibility: internal)
    static func _bindCaller<Caller>(_ model: inout SystemModel, id: MemberID<Caller>)
    /// Admit sends made inside this model, relative to
    /// this model. A model with members routes them onto its own queues; what leaves it is returned, as its outputs.
    /// A nil result marks a request blocked by capacity.
    @_documentation(visibility: internal)
    func _systemAbsorbing(_ requests: [_AuthoredRequest],
                          _ visit: (Self?, [TransitionEffectObservation], [_WirePost]) throws -> Void) throws
    /// The member's state for a report, each part under its path from the top model: `home.phone: ...`.
    @_documentation(visibility: internal)
    func _systemDescription(at path: String) throws -> [String]
    /// Whether the model is idle: no message waits on a wire at any depth inside it, and none of its inside steps is
    /// enabled. A model of `@Action` steps is always idle; a model with a `@Process` is idle when no turn can run.
    var isIdle: Bool { get throws }
    /// The inside steps that each `@Linked` member's actor takes, at any depth, one set for each member: see
    /// `SystemMachine._systemLinkedRunners`.
    @_documentation(visibility: internal)
    static var _systemLinkedRunners: [Set<Int>] { get }
    /// The deliveries of `@Linked` members' outputs to `@Outputs` methods, at any depth: see
    /// `SystemMachine._systemAnswerSteps`.
    @_documentation(visibility: internal)
    static var _systemAnswerSteps: Set<Int> { get }
    /// The dictionary members at any depth inside the model, by name and the model of their copies.
    @_documentation(visibility: internal)
    static var _systemCopyRoles: [(role: String, model: ObjectIdentifier)] { get }
}

/// A model of `@Action` steps: no inside step, each step through its own generated step, one part in a report.
extension SystemMemberMachine {
    /// One copy has a fixed roster of turn sites. Its owned children share that
    /// roster and its linked children are scheduled by the copy's own layout.
    /// A further dictionary would require another level of copy identity.
    @_documentation(visibility: internal)
    public static func _requireOwnedCopyStart(role: String) throws {
        guard _systemCopyRoles.isEmpty else {
            throw SystemMachineError.copiesNotBuilt(role, "nested dictionaries of copies")
        }
    }

    public static var _systemInsideStepCount: Int { 0 }

    public func _systemModelForStep() throws -> SystemModel { try _systemModel() }
    public static func _ownedProjection(_: SystemModel) throws -> Self { throw SystemMachineError.memberMismatch }

    public static var _inputNames: [String: String] { [:] }
    public static var _embeddedPosition: (field: String, constant: String?)? { nil }
    public static var _embeddedLocals: [String: Bool] { [:] }
    public static var _compiledSwiftDigest: String? { ReductionIdentity.digest(SystemModel.self) }
    public func _reductionConfiguration() throws -> TLAStateProjection? { nil }
    public func _restoringReductionState(_ state: TLAStateProjection) throws -> Self? { nil }
    public static var _hasReplies: Bool { false }
    public static func _hasReply(_: Action) -> Bool { false }

    public static func _systemFormalCall(for action: Action) throws -> FormalActionCall {
        throw LinkedDoorError.cannotSend(String(describing: Self.self))
    }

    public static func _systemFormalLabels(for _: Action) -> [String] { [] }

    /// A model without members has no linked deliveries to schedule.
    public static var _systemLinkedRunners: [Set<Int>] { [] }

    /// A model without members has no `@Linked` member whose outputs it takes.
    public static var _systemAnswerSteps: Set<Int> { [] }

    /// A model without members holds no copies.
    public static var _systemCopyRoles: [(role: String, model: ObjectIdentifier)] { [] }

    public static func _bindCaller<Caller>(_ model: inout SystemModel, id: MemberID<Caller>) {}

    /// A model without members has no box inside it to make a request.
    @_documentation(visibility: internal)
    public func _systemAbsorbing(_ requests: [_AuthoredRequest],
                                 _ visit: (Self?, [TransitionEffectObservation], [_WirePost]) throws -> Void) throws {
        guard requests.isEmpty else { throw SystemMachineError.requestInsideWiredMember }
        try visit(self, [], [])
    }

    public func _visitSystemInput(_ action: Action, services: ServiceCalls?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        try visitOutcomes(for: action, visit)
    }

    public func _visitSystemInside(_: Int, for _: Action?, services _: ServiceCalls?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {}

    /// Parameterized turns keep domain order. Stop the domain walk as soon as the visitor stops.
    @_documentation(visibility: internal)
    public func _visitSystemTurn(for selected: Action?, _ visit: (MachineOutcome<Self>) throws -> Bool,
                                 _ isTurn: (Action) -> Bool) throws {
        for candidate in try actionCandidates() where isTurn(candidate) && (selected == nil || selected == candidate) {
            var more = true
            try visitOutcomes(for: candidate) { event in
                more = try visit(event)
                return more
            }
            if !more { return }
        }
    }

    @_documentation(visibility: internal)
    public func _visitSystemTurn(of turn: Action, for selected: Action?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        if selected == nil || selected == turn { try visitOutcomes(for: turn, visit) }
    }

    public func _systemDescription(at path: String) throws -> [String] {
        [path + ": " + (try describeForReport(snapshot))]
    }

    /// No wire is inside the model: it is idle when none of its inside steps, the turns of its process, can run, as
    /// the engine model `SystemScheduling` decides.
    public var isIdle: Bool {
        get throws {
            let enabled = try (1..<Self._systemInsideStepCount + 1).filter { number in
                var found = false
                try _visitSystemInside(number, for: nil, services: nil) { event in
                    if case .step = event { found = true }
                    return true
                }
                return found
            }
            return SystemScheduling.isIdle(length: [], enabled: enabled, membersIdle: true)
        }
    }
}

/// The machine of a member without a Configuration: its starts need nothing from the model holding it. A member with
/// a Configuration supplies `_ConfiguredStarts`, and the model holding it builds that Configuration from its own.
public protocol UnconfiguredSystemMemberMachine: SystemMemberMachine {
    static func initialMachines() throws -> [Self]
    static func _memberStarts(checking: inout _FixedConfiguration?) throws -> [Self]
}

extension UnconfiguredSystemMemberMachine {
    public static func _memberStarts(checking _: inout _FixedConfiguration?) throws -> [Self] {
        try initialMachines()
    }
}

/// A configuration predicate of the holder itself. The checked declaration
/// binds its getter to the holder, never to the box storing its own fields.
@_documentation(visibility: internal)
public typealias SystemAssumption<Model> = (name: String, holds: @Sendable (Model) -> Bool)

/// Each larger observation includes the smaller projections. Only idle
/// requires a readiness check. Pending deliveries use the committed queues.
@_documentation(visibility: internal)
public enum _SystemObservation: Int, Sendable {
    case fields, pending, idle
}

/// A system's state filter is read on the whole authored value, independently of property selection.
@_documentation(visibility: internal)
public typealias SystemStateConstraint<Model> = (
    name: String, observesSystem: _SystemObservation, holds: @Sendable (Model) throws -> Bool
)

/// A check on both endpoints of a complete step, after synchronous handlers finish.
@_documentation(visibility: internal)
public typealias SystemActionConstraint<Model> = (
    name: String, observesSystem: _SystemObservation, allows: @Sendable (Model, Model) throws -> Bool
)

/// What `@TLAModel` writes for a system: its members, its wires, its passthroughs and its claims, in the order written.
public protocol SystemSpecification: Sendable {
    /// The author's system struct.
    associatedtype Model: _HeldFields
    /// The system's effects: one for each passed-through effect. A model holding the system wires them.
    associatedtype SystemEffects: WiredEffects
    /// The system's passed-through actions, as a model holding the system names them.
    associatedtype SystemActions
    /// The actions of the model's own part, which a `Wire` with an own end names: none for a model without one.
    associatedtype OwnAction: Hashable & Sendable = Never
    /// The effects of the model's own part, which a `Wire` from the model's own effect names.
    associatedtype OwnEffect = Never
    /// The bound owner's own calls and fields. Roles retain their own names.
    static func _inputCall(_ action: Action) throws -> (FormalActionCall, [String])?
    static func _boundCall(_ action: Action) -> FormalActionCall?
    static var _ownerRecord: (@Sendable (Model) throws -> TLAValue)? { get }
    /// The model's own Configuration: its `let` fields without a value. Its members' Configurations are built from it.
    associatedtype Configuration: GeneratedModelConfiguration = EmptyModelConfiguration
    /// What the app passes to start the system: `any Model.Services`, the services its own part and its members ask.
    associatedtype Gateway: Sendable = NoServices
    /// The system's actions: one for each passed-through action, the deliveries of its wires, and the
    /// inside steps of each member, under the member's role.
    associatedtype Action: Hashable & Sendable
    associatedtype Property: Hashable & CaseIterable & Sendable
    /// What leaves the system, as an application receives it: the generated `Output` enum, one case for each
    /// `Passthrough` line and own output, by its public name, with the output's values.
    associatedtype Output: Sendable
    static var name: String { get }
    /// The output of a request that left the system: `request`'s public name and values as a case of `Output`.
    static func output(_ request: TransitionEffectObservation) throws -> Output
    /// Operations and fields on the enclosing value have no member slot.
    static func _networkRoots(_ parts: SystemModels) throws -> [Model]
    static func _receive(_ response: any Sendable, address: LinkedReturnAddress, on model: inout Model) throws
    static func _visitOwnerInputs(_ model: Model, _ visit: (Action) throws -> Void) throws
    static func _ownerFinished(_ model: Model) -> Bool
    static var _ownerInputs: [String: String] { get }
    static var _ownerTurnCount: Int { get }
    static var _ownerChecksDeadlock: Bool { get }
    static func _ownAction(_ action: Action) -> OwnAction?
    static func _ownerCall(_ action: OwnAction) throws -> FormalActionCall
    static func _ownerLabels(_ action: OwnAction) -> [String]
    static func _ownerReplies(_ action: OwnAction) -> Bool
    static func _ownerLocation(_ name: String) -> AuthoredBranchLocation?
    static func _ownerFairness(_ model: Model) throws -> [MachineFairnessCondition<SystemSnapshot, Action>]
    static func _ownerFields(_ model: Model) -> [(name: String, value: String)]
    static func _ownerProjection(_ model: Model, exported: Bool) throws -> TLAStateProjection
    static var _ownerPosition: (field: String, constant: String?)? { get }
    static var _ownerLocals: [String: Bool] { get }
    static var members: [SystemMember<Self>] { get }
    /// Source information used only when explaining a counterexample.
    static var _bindings: [SystemLinkReference] { get }
    static var _requirements: [String] { get }
    /// An empty family has a site but no binding.
    static func _visitOwnerBindings<E: Error>(_ model: Model, _ visit: (_OwnedTurn) throws(E) -> Void) throws(E)
    static func _ownerAction(_ turn: _OwnedTurn) -> Action?
    static func _takeOwnerTurn(_ turn: _OwnedTurn, on model: inout Model, services: ServiceCalls?) throws -> Bool
    static var _links: [SystemLink] { get }
    static func _insideAction(_ action: Action) -> (Int, any Hashable & Sendable)?
    static var wires: [SystemWire<Self>] { get }
    /// Counts in checked port order. Port zero belongs to the enclosing holder.
    static func _sends(_ action: Action) -> LinkSlots
    /// The resolved row for one physical turn, including carried queue deliveries.
    static func _sends(_ site: _OwnedTurn) -> LinkSlots
    /// The `@Outputs` methods for the `@Owned` members, in the order written: each takes its member's outputs inside
    /// the step that makes them. A `@Linked` member's method is a wire: its outputs are in flight.
    static var handlers: [SystemHandler<Self>] { get }
    /// What the SwiftTLAGate plugin's reading of the whole module proved about swapping the values of the model with
    /// its members. Nil when the plugin did not run.
    static var _valueSymmetry: ValueSymmetryRecord? { get }
    /// The `Passthrough` lines, in the order written. `Ignored` lines need no table: an effect no line carries is dropped.
    static var passthroughs: [SystemPassthrough<Self>] { get }
    static var claims: [SystemClaim<Self>] { get }
    static var _assumptions: [SystemAssumption<Model>] { get }
    static var _stateConstraints: [SystemStateConstraint<Model>] { get }
    static var _actionConstraints: [SystemActionConstraint<Model>] { get }
    /// The built-in check that no queue holds more than its capacity, when the system has a wire.
    static var queueOverfill: Property? { get }
    /// The built-in check that every receiver takes the message at the front of its queue, when the system has a wire.
    static var unacceptedMessage: Property? { get }
    /// The author's struct with its own part and each member at its state.
    static func load(_ members: SystemModels) throws -> Model
    /// Whether this declaration or any of its children needs network startup, even when a family is empty.
    static var _hasLinkedMembers: Bool { get }
    /// The complete owned start set. An empty set means that no start is possible.
    static func _ownedInitialValues(configuration: Configuration, checking: inout _FixedConfiguration?) throws -> [Model]
    /// The fixed settings of a target constructed by a refinement.
    static func _refinementConfiguration(of model: Model) -> Configuration
    /// A dictionary client may use the links supplied by its holder.
    static func bindCaller<Caller>(_ model: inout Model, id: MemberID<Caller>)
    /// Runs the author's method of the own action `action` on `model`.
    static func perform(_ action: OwnAction, on model: inout Model) throws -> TransitionEffectObservation?
    /// Each member's machine in declaration order.
    static func store(_ model: Model, into members: SystemModels) throws -> [SystemMemberState]
    /// What the model's own part said in a step, taken from the model.
    static func _said(_ model: inout Model) -> [TransitionEffectObservation]
}

extension SystemSpecification where Model: _LinkedComposable, Model._Turn == _OwnedTurn, Model._Action == Action {
    public static func _ownerAction(_ turn: _OwnedTurn) -> Action? { Model._ownedAction(turn) }
    public static func _takeOwnerTurn(_ turn: _OwnedTurn, on model: inout Model, services: ServiceCalls?) throws -> Bool {
        try model._take(turn, includeStutters: false, services: services)
    }
}

extension SystemSpecification {
    public static func _networkRoots(_: SystemModels) throws -> [Model] { throw SystemMachineError.memberMismatch }
    public static func _receive(_: any Sendable, address _: LinkedReturnAddress, on _: inout Model) throws {
        throw SystemMachineError.memberMismatch
    }
    public static func _visitOwnerInputs(_: Model, _: (Action) throws -> Void) throws {}
    public static func _ownerFinished(_: Model) -> Bool { true }
    public static var _ownerInputs: [String: String] { [:] }
    public static var _ownerTurnCount: Int { 0 }
    public static var _ownerChecksDeadlock: Bool { true }
    public static func _ownAction(_ action: Action) -> OwnAction? { nil }
    public static func _ownerCall(_ action: OwnAction) throws -> FormalActionCall { throw SystemMachineError.memberMismatch }
    public static func _ownerLabels(_ action: OwnAction) -> [String] { [] }
    public static func _ownerReplies(_ action: OwnAction) -> Bool { false }
    public static func _ownerLocation(_ name: String) -> AuthoredBranchLocation? { nil }
    public static func _ownerFairness(_ model: Model) throws -> [MachineFairnessCondition<SystemSnapshot, Action>] { [] }
    public static func _ownerFields(_ model: Model) -> [(name: String, value: String)] { [] }
    public static func _ownerProjection(_ model: Model, exported: Bool) throws -> TLAStateProjection { try _nativeFormalProjection([]) }
    public static var _ownerPosition: (field: String, constant: String?)? { nil }
    public static var _ownerLocals: [String: Bool] { [:] }
    public static func bindCaller<Caller>(_ model: inout Model, id: MemberID<Caller>) {}
    public static func _inputCall(_ action: Action) throws -> (FormalActionCall, [String])? {
        for entry in passthroughs {
            guard let input = entry.input, let arguments = try input.sentArguments(action) else { continue }
            return (.init(name: entry.name, arguments: arguments), input.sentLabels(action) ?? [])
        }
        return nil
    }
    public static func _boundCall(_: Action) -> FormalActionCall? { nil }
    public static var _ownerRecord: (@Sendable (Model) throws -> TLAValue)? { nil }
    public static var _hasLinkedMembers: Bool { false }
    public static func _ownedInitialValues(configuration _: Configuration, checking _: inout _FixedConfiguration?) throws -> [Model] {
        throw SystemMachineError.memberMismatch
    }
    /// An own part without an `@Outputs` enum says nothing.
    public static func _said(_ model: inout Model) -> [TransitionEffectObservation] { [] }
    public static func _visitOwnerBindings<E: Error>(_: Model, _ visit: (_OwnedTurn) throws(E) -> Void) throws(E) {
        for index in 0..<_ownerTurnCount {
            try visit(_OwnedTurn(number: index + 1, box: 0, turn: index + 1))
        }
    }

    public static func _ownerAction(_: _OwnedTurn) -> Action? { nil }
    public static func _takeOwnerTurn(_: _OwnedTurn, on _: inout Model, services _: ServiceCalls?) throws -> Bool {
        throw SystemMachineError.memberMismatch
    }

    /// The network schedules only the owner's prefix. Members have their own physical sites.
    static func visitOwnerTurns(_ model: Model, at site: Int? = nil, _ visit: (_OwnedTurn, Action) throws -> Void) throws {
        try _visitOwnerBindings(model) { turn in
            guard site == nil || turn.turn == site else { return }
            guard let action = _ownerAction(turn) else { throw SystemMachineError.memberMismatch }
            try visit(turn, action)
        }
    }

    static func takeOwnerTurn(_ turn: _OwnedTurn, on model: inout Model, services: ServiceCalls?) throws {
        var moved = false
        if _AuthoredAssertions.live {
            moved = try _takeOwnerTurn(turn, on: &model, services: services)
        } else {
            // Report the first failing assertion at its authored line, including during handler replay.
            try _checkingAssertions(_AuthoredAssertions(sites: [])) {
                moved = try _takeOwnerTurn(turn, on: &model, services: services)
            }
        }
        guard moved else { throw Refusal(reason: "The process cannot take this turn") }
    }

    public static var _bindings: [SystemLinkReference] { [] }
    public static var _requirements: [String] { [] }
    public static var _links: [SystemLink] { [] }
    public static var _valueSymmetry: ValueSymmetryRecord? { nil }

    /// Every claim of every member, under its role. A member without claims adds none.
    public static var memberProperties: [Property] { members.flatMap(\.properties) }

    /// Offer the holder's authored inputs before its members' passthroughs.
    static func visitInputs(at models: SystemModels, selected: Action?, supplied: Bool, services: ServiceCalls?,
                            admits: (Action) throws -> Bool,
                            _ visit: (Action, SystemBoxEvent) throws -> Void) throws {
        func offer(_ action: Action) throws {
            guard let own = _ownAction(action) else { throw SystemMachineError.memberMismatch }
            guard try admits(action) else { return try visit(action, .capacityRejected) }
            do {
                var response: TransitionEffectObservation?
                try visitOwn(models, services: services, { response = try perform(own, on: &$0) }) { event in
                    guard case .step(var step, let branch, let taken, let nested) = event else { return try visit(action, event) }
                    step.reply = response
                    try visit(action, .step(step, branch: branch, taken: taken, nested: nested))
                }
            } catch let reason as NativeMachineEvaluationError where reason.isModelEvaluationFailure {
                throw MachineActionEvaluationFailure(action: action, reason: reason)
            }
        }
        if let selected, _ownAction(selected) != nil {
            if supplied { return try offer(selected) }
            return try _visitOwnerInputs(models._root(as: Model.self)) { action in
                if selected == action { try offer(action) }
            }
        }
        if selected == nil, !_ownerInputs.isEmpty { try _visitOwnerInputs(models._root(as: Model.self), offer) }
        for passthrough in passthroughs {
            guard let input = passthrough.input else { continue }
            if let selected, input.memberAction(selected) == nil { continue }
            let candidates: [Action]
            if supplied, let selected {
                candidates = [selected]
            } else {
                candidates = try input.candidates(models.members[passthrough.member])
            }
            for action in candidates where selected == nil || action == selected {
                do {
                    try input.send(models.members, action, services) { try visit(action, $0) }
                } catch let reason as NativeMachineEvaluationError where reason.isModelEvaluationFailure {
                    throw MachineActionEvaluationFailure(action: action, reason: reason)
                }
            }
            if supplied { return }
        }
    }

    /// Route each request into the actual receiver's driver. Return the
    /// passed-through requests, under their public names, as the step's outputs. A request no line carries is an
    /// ignored effect, and is dropped: Swift checks that the wiring names every effect of every member, also the
    /// passed-through effects of a wired member (`_EveryEffect`).
    static func route(_ requests: [SystemBoxRequest], into states: inout [SystemMemberState],
                      routes: SystemRoutes<Self>, leases: inout LinkedLeases) throws
        -> (outputs: [TransitionEffectObservation], posts: [_WirePost]) {
        guard !requests.isEmpty else { return ([], []) }
        let members = Self.members
        var posts: [_WirePost] = []
        var outputs: [TransitionEffectObservation] = []
        let wires = routes.wires
        for made in requests {
            var request = made.request
            var sender = made.box
            let door = LinkedDoorSend.isDoorMessage(request)
            if door {
                if request.arguments.isEmpty, request.retirement == nil {
                    try retireCopy(request, routes: routes, states: &states, leases: &leases, outputs: &outputs)
                    continue
                }
                if made.box != members.count, let binding = routes.binding(from: made.box, effect: request.baseName) {
                    request = request.renamed(LinkedDoorSend.effectName(binding.target))
                    let hop = LinkedReturnAddress.Hop(role: members[made.box].role,
                                                      requirement: binding.requirement, copy: request.copyNumber)
                    request.address?.hops.insert(hop, at: 0)
                    request.retirement?.insert(hop, at: 0)
                    request.copyNumber = nil
                    sender = members.count
                }
                if routes.forwards(request.baseName) {
                    outputs.append(request)
                    continue
                }
            }
            if made.box == members.count && !door {
                outputs.append(request)
                continue
            }
            if let path = request.retirement {
                leases.retire(path)
                continue
            }
            let destination = routes.destination(of: request, from: made.box, sender: sender, owner: members.count)
            if destination > 0 {
                let index = destination - 1
                let wire = wires[index]
                let other = wire.counterpart
                if let address = request.address {
                    if wire.carried != nil {
                        guard request.lease == nil,
                              let boxes = SystemMachine<Self>.recipient(address.hops[...], service: address.service,
                                                                        from: members[wire.linkedMember].role),
                              let other else {
                            throw SystemMachineError.memberMismatch
                        }
                        let (slots, overflow) = wire.capacity.addingReportingOverflow(wires[other].capacity)
                        guard !overflow else { throw SystemMachineError.exceededQueueBound }
                        request.lease = try leases.reserve(address, on: wire.endpoint, through: boxes, capacity: slots)
                    } else {
                        throw SystemMachineError.memberMismatch
                    }
                }
                request.copyNumber = nil
                try states[wire.linkedMember].updateDriver(for: wire.copyNumber) { _, driver in
                    guard let driver else { throw SystemMachineError.memberMismatch }
                    return try wire.post(driver, request)
                }
                if _TakenOutputs.recording { posts.append(wires[index].publication(request, in: members)) }
            } else if destination < 0 {
                outputs.append(request.renamed(routes.output(destination)))
            } else if request.address != nil {
                throw SystemMachineError.memberMismatch
            }
        }
        return (outputs, posts)
    }

    /// Rebind child storage on the holder that committed, including changes to child copies.
    static func updatedOwner(_ owner: NetworkOwner?, _ members: [SystemMemberState],
                             _ configuration: SystemConfiguration, queues: [any WireMailbox]) throws -> NetworkOwner {
        var models = SystemModels(members: members, configuration: configuration, owner: owner)
        let wires = SystemMachine<Self>.wires(for: members)
        guard queues.count == wires.count else { throw SystemMachineError.memberMismatch }
        for (wire, queue) in zip(wires, queues) {
            let role = WireStorage.Role(index: wire.linkedMember, copy: wire.copyNumber)
            if wire.carried == nil {
                models.installing[role, default: .init()].outbox = queue
            } else {
                models.installing[role, default: .init()].inbox = queue
            }
        }
        return try NetworkOwner(load(models))
    }

    /// One run per choice on the whole authored value, with sends from the
    /// checked door that issued them. A refusal discards the entire attempt.
    static func visitOwn(_ models: SystemModels, continuingOutput: Bool = false, receiving: ReceiverDemand? = nil,
                         services: ServiceCalls?,
                         _ body: (inout Model) throws -> Void, _ visit: SystemBoxVisitor) throws {
        let taken = _TakenOutputs.recording ? Locked(_TakenOutputs.Capture()) : nil
        // A synchronous handler sees the preceding handler's installed members.
        // All other operations already start from the bound root.
        let root = try continuingOutput ? load(models) : models._root(as: Model.self)
        let bind = try services?.binding(for: Model.self)
        try _forEachAuthoredSuccessor(of: root, continuingOutput: continuingOutput, receiving: receiving, { model in
            try visit(.attempt)
            taken?.withLock { $0.taken.removeAll(keepingCapacity: true) }
            try bind?(&model, services)
            do {
                try _TakenOutputs.capture(in: taken) { try body(&model) }
            } catch let refusal as Refusal where refusal.rejectedDemand != nil {
                try visit(.capacityRejected)
                throw refusal
            }
            try bind?(&model, nil)
        }, said: _said, requests: { next, made in
            try receiving?.accepted()
            try visitStored(next, made, models) { event in
                guard let taken, case .step(let step, let branch, _, let nested) = event else { return try visit(event) }
                try visit(.step(step, branch: branch, taken: taken.withLock { $0.taken }, nested: nested))
            }
        })
    }

    @inline(__always)
    static func visitStored(_ next: Model, _ made: [_AuthoredRequest], _ models: SystemModels, _ visit: SystemBoxVisitor) throws {
        let stored = try store(next, into: models)
        try absorb(made, into: stored) { step in
            guard var step else { return try visit(.capacityRejected) }
            step.owner = NetworkOwner(next)
            try visit(.step(step))
        }
    }

    /// An own send goes to this holder's wires. Each nested member admits its
    /// own sends and returns only the outputs that actually leave it.
    static func absorb(_ made: [_AuthoredRequest], into stored: [SystemMemberState],
                       _ visit: (SystemBoxStep?) throws -> Void) throws {
        var requests: [SystemBoxRequest] = []
        var inside: [Int: [_AuthoredRequest]] = [:]
        let boxes = members
        for request in made {
            if let role = request.owner.first {
                guard let box = boxes.firstIndex(where: { $0.role == role }), stored.indices.contains(box) else {
                    throw SystemMachineError.requestInsideWiredMember
                }
                inside[box, default: []].append(.init(owner: request.owner.dropFirst(),
                                                    callerCopy: request.callerCopy, output: request.output))
            } else {
                guard request.callerCopy == nil else { throw SystemMachineError.requestInsideWiredMember }
                requests.append(SystemBoxRequest(box: boxes.count, request: request.output))
            }
        }
        let groups = inside.sorted { $0.key < $1.key }
        func combine(_ index: Int, _ states: [SystemMemberState], _ pending: [SystemBoxRequest], _ posts: [_WirePost]) throws {
            guard index < groups.count else {
                var result = SystemBoxStep(members: states.enumerated().map {
                    SystemBoxState(box: $0.offset, member: $0.element)
                }, requests: pending)
                result.posts = posts
                return try visit(result)
            }
            let (box, made) = groups[index]
            try boxes[box].absorbing(states[box], made) { member, outputs, published in
                guard let member else { return try visit(nil) }
                var changed = states
                changed[box] = member
                try combine(index + 1, changed, pending + outputs.map { SystemBoxRequest(box: box, request: $0) }, posts + published)
            }
        }
        try combine(0, stored, requests, [])
    }

    /// `step` from `models` with every output of an `@Owned` member taken inside it: each by its `@Outputs` method,
    /// oldest first, also those the methods make in turn, or dropped when the method's case only breaks. One step for
    /// each way the methods run; none when a method refuses. What is left is the step's requests to route.
    static func settle(_ step: SystemBoxStep, from models: SystemModels, services: ServiceCalls?,
                       _ visit: SystemBoxVisitor) throws {
        let handlers = Self.handlers
        guard !handlers.isEmpty else { return try visit(.step(step)) }
        try settle(step, from: models, services: services, handlers, [], visit)
    }

    private static func settle(_ step: SystemBoxStep, from models: SystemModels, services: ServiceCalls?,
                               _ handlers: [SystemHandler<Self>],
                               _ taken: [HandlerInvocation], _ visit: SystemBoxVisitor) throws {
        var requests = step.requests
        guard let index = requests.firstIndex(where: { request in
            !LinkedDoorSend.isDoorMessage(request.request) && handlers.contains { $0.sender == request.box }
        }),
              let handler = handlers.first(where: { $0.sender == requests[index].box }) else { return try visit(.step(step, taken: taken)) }
        let request = requests.remove(at: index).request
        guard !handler.dropped.contains(String(request.baseName)) else {
            var remaining = step
            remaining.requests = requests
            return try settle(remaining, from: models, services: services, handlers, taken, visit)
        }
        var current = models.members
        for box in step.members { current[box.box] = box.member }
        let parts = SystemModels(members: current, configuration: models.configuration, owner: step.owner ?? models.owner)
        try handler.run(parts, request, services) { event in
            guard case .step(let handled, _, let consumed, _) = event else {
                if case .capacityRejected = event { try visit(event) }
                return
            }
            // A handler executes on the whole holder. Its store already includes
            // every preceding change, including member insertions and removals.
            var next = handled
            next.requests = requests + handled.requests
            next.posts = step.posts + handled.posts
            let observed = consumed.isEmpty ? taken : taken + consumed
            try settle(next, from: models, services: services, handlers, observed, visit)
        }
    }
}

/// The `@Outputs` method of an `@Owned` member: it takes each output of the member at `sender` inside the step that
/// makes it, on the whole holder.
public struct SystemHandler<Spec: SystemSpecification>: Sendable {
    let sender: Int
    /// The outputs whose case of the method only breaks: they are dropped.
    let dropped: Set<String>
    let run: @Sendable (SystemModels, TransitionEffectObservation, ServiceCalls?, SystemBoxVisitor) throws -> Void

    public init<Sender: SystemMemberMachine & LiveMachine>(
        copiesFrom sender: Int, _: Sender.Type, method: String, location: AuthoredBranchLocation?,
        handler: @escaping @Sendable (inout Spec.Model, Sender.Output, MemberID<Sender.SystemModel>) throws -> Void,
        dropping dropped: Set<String> = []
    ) {
        self.sender = sender
        self.dropped = dropped
        run = { models, message, services, visit in
            guard let number = message.copyNumber else { throw SystemMachineError.memberMismatch }
            let output = try Sender._liveOutput(message)
            let id = MemberID<Sender.SystemModel>(number: number)
            try Spec.visitOwn(models, continuingOutput: true, services: services, {
                _TakenOutputs.record(message, from: Spec.members[sender].role, handler: method,
                                     location: location, copy: id.description)
                try handler(&$0, output, id)
            }, visit)
        }
    }

    public init<Sender: SystemMemberMachine & LiveMachine>(
        from sender: Int, _: Sender.Type, method: String, location: AuthoredBranchLocation?,
        handler: @escaping @Sendable (inout Spec.Model, Sender.Output) throws -> Void,
        dropping dropped: Set<String> = []
    ) {
        self.sender = sender
        self.dropped = dropped
        run = { models, message, services, visit in
            let output = try Sender._liveOutput(message)
            try Spec.visitOwn(models, continuingOutput: true, services: services, {
                _TakenOutputs.record(message, from: Spec.members[sender].role, handler: method,
                                     location: location)
                try handler(&$0, output)
            }, visit)
        }
    }
}

public enum SystemMachineError: Error, Equatable, Sendable {
    /// A step lacks a finite reservation or published more messages than it allows.
    case exceededQueueBound
    /// A member's state is not of the member's model. A system always stores each member's own machine.
    case memberMismatch
    /// No complete value exists on which to ask this authored fixed getter.
    case noAssumptionReceiver(model: String, name: String)
    case unresolvedLink(String)
    /// An own action called an action inside a wired member that made a request. Only a member's own actions, called
    /// directly, request as the member.
    case requestInsideWiredMember
    /// The dictionary member named first holds copies in a way that is not built yet: the second names it.
    case copiesNotBuilt(String, String)
    /// `#check` bounds a name that is no dictionary member of the model; the second lists those there are.
    case copiesBound(String, [String])
    /// `#check` gives copies of one model different bounds; the second lists every path to copies of that model.
    case copiesBoundsDiffer(String, [String])
    /// The dictionary member has no bound: `#check(Model.self, copies: [\.devices: 3])`.
    case copiesUnbounded(String)
}

/// One member's machine at one state of a system: one machine, or, for a dictionary of copies, one machine for each
/// copy, by the number of its `MemberID`, in increasing order.
public struct SystemMemberState: Hashable, Sendable {
    /// The member's machine, or nil for a dictionary of copies.
    let base: (any SystemMemberMachine)?
    var driver: (any PhysicalDriver)?
    /// The copies of a dictionary member, by id number in increasing order. Empty for a member that is one model.
    private(set) var copies: [SystemMemberCopy]

    init(_ base: any SystemMemberMachine, driver: (any PhysicalDriver)? = nil) {
        self.base = base
        self.driver = driver
        copies = []
    }

    /// The copies `copies`, in any order.
    init(copies: [SystemMemberCopy]) {
        base = nil
        driver = nil
        self.copies = copies.sorted { $0.number < $1.number }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        guard let left = lhs.base else {
            guard rhs.base == nil, lhs.copies.count == rhs.copies.count else { return false }
            for (left, right) in zip(lhs.copies, rhs.copies) {
                let machine: any SystemMemberMachine = left.machine
                guard left.number == right.number, sameMemberSnapshot(machine, right.machine) else { return false }
            }
            return true
        }
        guard let right = rhs.base else { return false }
        return sameMemberSnapshot(left, right)
    }

    public func hash(into hasher: inout Hasher) {
        if let base { return hashMemberSnapshot(base, into: &hasher) }
        hasher.combine(copies.count)
        for copy in copies {
            hasher.combine(copy.number)
            hashMemberSnapshot(copy.machine, into: &hasher)
        }
    }

    func machine<Machine: SystemMemberMachine>(as _: Machine.Type) throws -> Machine {
        guard let machine = base as? Machine else { throw SystemMachineError.memberMismatch }
        return machine
    }

    /// The copies of a dictionary member whose machine is `Machine`, by id number in increasing order.
    func copies<Machine: SystemMemberMachine>(as _: Machine.Type) throws -> [(number: Int, machine: Machine)] {
        guard base == nil else { throw SystemMachineError.memberMismatch }
        return try copies.map { copy in
            guard let machine = copy.machine as? Machine else { throw SystemMachineError.memberMismatch }
            return (number: copy.number, machine: machine)
        }
    }

    /// The machines the member holds: its one machine, or each copy's.
    func replacing(_ index: Int, with machine: some SystemMemberMachine, requests: [TransitionEffectObservation]) -> SystemMemberStep {
        var updated = copies
        let number = copies[index].number
        updated[index] = SystemMemberCopy(number: number, machine: machine)
        return SystemMemberStep(member: SystemMemberState(copies: updated), requests: requests.map {
            var output = $0
            output.copyNumber = number
            return output
        })
    }

    func driver(for copy: Int?) -> (any PhysicalDriver)? {
        guard let copy else { return driver }
        return copies.first { $0.number == copy }?.driver
    }

    /// Reuse an installed driver by role and ID. A process can change its
    /// receiver without consuming either FIFO. A new copy starts empty.
    mutating func installDrivers<Spec: SystemSpecification>(
        at box: Int, from before: Self, on layout: @autoclosure () -> SystemRoutes<Spec>
    ) throws {
        func bind(_ subject: any SystemMemberMachine, copy: Int?) throws -> (any PhysicalDriver)? {
            if let current = before.driver(for: copy) { return try current.replacingReceiver(subject) }
            let routes = layout()
            return try routes.receiver(for: box, copy: copy)?.start(subject, with: routes.wires)
        }
        if let base {
            if driver == nil { driver = try bind(base, copy: nil) }
            return
        }
        for index in copies.indices where copies[index].driver == nil {
            copies[index].driver = try bind(copies[index].machine, copy: copies[index].number)
        }
    }

    mutating func updateDriver(for copy: Int?,
                               _ transform: (any SystemMemberMachine, (any PhysicalDriver)?) throws -> any PhysicalDriver) throws {
        if let copy, let index = copies.firstIndex(where: { $0.number == copy }) {
            copies[index].driver = try transform(copies[index].machine, copies[index].driver)
        } else if copy == nil, let base {
            driver = try transform(base, driver)
        } else {
            throw SystemMachineError.memberMismatch
        }
    }

    var machines: [any SystemMemberMachine] { base.map { [$0] } ?? copies.map(\.machine) }
}

/// One copy of a dictionary member: the number of its `MemberID` and its machine.
struct SystemMemberCopy: Sendable {
    let number: Int
    let machine: any SystemMemberMachine
    var driver: (any PhysicalDriver)?
}

private func sameMemberSnapshot<Machine: SystemMemberMachine>(_ lhs: Machine, _ rhs: any SystemMemberMachine) -> Bool {
    guard let rhs = rhs as? Machine else { return false }
    return lhs.snapshot == rhs.snapshot
}

private func hashMemberSnapshot<Machine: SystemMemberMachine>(_ machine: Machine, into hasher: inout Hasher) {
    hasher.combine(machine.snapshot)
}

/// The boxes' models at one state of a system, for building the author's system struct.
public struct SystemModels: Sendable {
    let members: [SystemMemberState]
    /// The current row's FIFO views. Only the installed driver retains them.
    var queues: [any WireMailbox] = []
    var installing: [WireStorage.Role: DriverQueues] = [:]
    /// The model's own Configuration, which the author's struct holds in its `let` fields.
    let configuration: SystemConfiguration
    let owner: NetworkOwner?
    let child: [WireStorage.Role: WireStorage]
    private let supplied: [SystemLinkReference]?
    let leases: LinkedLeases
    /// What a claim reads beside the boxes: the messages waiting on each of the model's own wires, oldest first, and
    /// whether the model is idle. Nil for the struct a step runs the author's method on, which reads neither.
    let observed: (wires: [(member: Int, output: Bool, copy: TLAValue?, count: Int)], isIdle: Bool?)?

    /// The boxes, for a step that runs the author's method on the struct, or stores the boxes back from it.
    init(members: [SystemMemberState], configuration: SystemConfiguration, owner: NetworkOwner? = nil,
         leases: LinkedLeases = LinkedLeases(), child: [WireStorage.Role: WireStorage] = [:],
         supplied: [SystemLinkReference]? = nil) {
        self.child = child
        self.supplied = supplied
        self.members = members
        self.configuration = configuration
        self.owner = owner
        self.leases = leases
        observed = nil
    }

    /// The boxes and what a claim reads beside them.
    init(members: [SystemMemberState], configuration: SystemConfiguration, owner: NetworkOwner? = nil,
         wires: [(member: Int, output: Bool, copy: TLAValue?, count: Int)], isIdle: Bool?) {
        self.members = members
        self.configuration = configuration
        self.owner = owner
        leases = LinkedLeases()
        child = [:]
        supplied = nil
        observed = (wires: wires, isIdle: isIdle)
    }

    /// The model's own Configuration, as the generated `load` builds the author's struct with it.
    public func _configuration<Configuration>(as _: Configuration.Type) throws -> Configuration {
        guard let configuration = configuration.value as? Configuration else { throw SystemMachineError.memberMismatch }
        return configuration
    }

    /// Whether the model is idle, for a claim; nil for a step.
    public var _isIdle: Bool? { observed?.isIdle }

    /// The messages waiting on the model's own wires, for a claim: wire by wire in the order written, oldest first on
    /// each. Use the actual endpoint, direction and copy of each physical wire. A service may have
    /// either a dedicated result outbox or a single outbox shared with its ordinary outputs.
    public func _pendingDeliveries<Delivery>(_ delivery: (Int, Bool, TLAValue?) throws -> Delivery) rethrows
        -> [Delivery]? {
        guard let observed else { return nil }
        return try observed.wires.flatMap { wire in
            try (0..<wire.count).map { _ in try delivery(wire.member, wire.output, wire.copy) }
        }
    }

    private func load<Machine: SystemMemberMachine>(_ machine: Machine) throws -> Machine.SystemModel {
        if observed?.isIdle == nil { return try machine._systemModelForStep() }
        return try machine._systemModel()
    }

    /// The author's struct of the box at `index`, whose machine is `Machine`.
    public func model<Machine: SystemMemberMachine>(_ index: Int, as _: Machine.Type) throws -> Machine.SystemModel {
        try project(index, as: Machine.self, load)
    }

    private func project<Machine: SystemMemberMachine, Value>(
        _ index: Int, as _: Machine.Type, _ read: (Machine) throws -> Value
    ) throws -> Value {
        guard members.indices.contains(index) else { throw SystemMachineError.memberMismatch }
        return try read(members[index].machine(as: Machine.self))
    }

    /// The enclosing value retains its own control and settings while child machines advance.
    @_documentation(visibility: internal)
    public func _root<Model>(as _: Model.Type) throws -> Model {
        guard let model = owner?.value as? Model else { throw SystemMachineError.memberMismatch }
        return model
    }

    @_documentation(visibility: internal)
    public func _door<Member: SystemMemberModel & Model>(
        _ index: Int, of _: Member.Type, role: String
    ) throws -> LinkedDoor<Member> {
        try project(index, as: _CheckedSubject<Member>.self) {
            try LinkedDoor(bound: $0, role: role, queues: installing[.init(index: index, copy: nil)],
                           current: members[index].driver)
        }
    }

    @_documentation(visibility: internal)
    public func _doors<Member: SystemMemberModel & Model>(
        _ index: Int, of _: Member.Type, role: String
    ) throws -> LinkedCopies<Member> {
        guard members.indices.contains(index), members[index].base == nil else { throw SystemMachineError.memberMismatch }
        var bound: [MemberID<Member>: LinkedDoor<Member>] = [:]
        for copy in members[index].copies {
            guard let subject = copy.machine as? _CheckedSubject<Member> else { throw SystemMachineError.memberMismatch }
            let pair = installing[.init(index: index, copy: copy.number)]
            bound[MemberID(number: copy.number)] = try LinkedDoor(bound: subject, role: role, queues: pair,
                                                                 current: copy.driver)
        }
        return LinkedCopies(bound: bound, role: role)
    }

    /// Reading a door never reconstructs an installed receiver.
    @_documentation(visibility: internal)
    public func stored<Member: SystemMemberModel & Model>(
        _ index: Int, as machine: _CheckedSubject<Member>.Type, _ door: LinkedDoor<Member>
    ) throws -> SystemMemberState {
        switch door.binding {
        case .bound(let driver, let child):
            return try SystemMemberState(LinkedDoor.subject(driver, child: child), driver: driver)
        case .fresh(let member): return try stored(index, as: machine, member)
        case .required: throw SystemMachineError.memberMismatch
        }
    }

    private func install<Machine: SystemMemberMachine>(
        _ model: Machine.SystemModel, as _: Machine.Type, at index: Int, bindings: [SystemLinkReference]
    ) throws -> Machine {
        let names = Set(bindings.filter { $0.box == index }.map(\.requirement))
        let context = SystemLinkReference.Start(supplied: names, pools: configuration.pools)
        return try SystemLinkReference.$enclosing.withValue(context) { try Machine._ownedProjection(model) }
    }

    private func project<Machine: SystemMemberMachine>(
        _ index: Int, copy: Int?, as _: Machine.Type, _ model: Machine.SystemModel
    ) throws -> Machine {
        let role = WireStorage.Role(index: index, copy: copy)
        guard let storage = child[role] else {
            guard let supplied else { return try Machine._ownedProjection(model) }
            return try install(model, as: Machine.self, at: index, bindings: supplied)
        }
        guard let provider = Machine.self as? any LinkedProvider.Type,
              let restored = try provider.mounting(model, on: storage) as? Machine else {
            throw SystemMachineError.memberMismatch
        }
        return restored
    }

    /// The box at `index`, whose machine is `Machine`, at the state that `model` holds.
    public func stored<Machine: SystemMemberMachine>(_ index: Int, as _: Machine.Type, _ model: Machine.SystemModel) throws
        -> SystemMemberState {
        if members.isEmpty { return SystemMemberState(try project(index, copy: nil, as: Machine.self, model)) }
        guard members.indices.contains(index) else { throw SystemMachineError.memberMismatch }
        return SystemMemberState(try members[index].machine(as: Machine.self)._systemStored(model))
    }
}

extension SystemModels {
    /// The author's structs of the copies at `index`, a dictionary member whose machine is `Machine`, by id.
    public func copies<Machine: SystemMemberMachine>(_ index: Int, as _: Machine.Type) throws
        -> [MemberID<Machine.SystemModel>: Machine.SystemModel] {
        try mapCopies(index, as: Machine.self) { id, machine in
            var model = try load(machine)
            Machine._bindCaller(&model, id: id)
            return model
        }
    }

    /// A linked copy takes its own step. Its enclosing box addresses the
    /// outputs of that step with the copy's ID, including any supplied sends.
    @_documentation(visibility: internal)
    public func _linkedCopies<Machine: SystemMemberMachine>(_ index: Int, as _: Machine.Type) throws
        -> [MemberID<Machine.SystemModel>: Machine.SystemModel] {
        try mapCopies(index, as: Machine.self) { _, machine in try load(machine) }
    }

    private func mapCopies<Machine: SystemMemberMachine, Value>(
        _ index: Int, as _: Machine.Type, _ read: (MemberID<Machine.SystemModel>, Machine) throws -> Value
    ) throws -> [MemberID<Machine.SystemModel>: Value] {
        guard members.indices.contains(index) else { throw SystemMachineError.memberMismatch }
        var models: [MemberID<Machine.SystemModel>: Value] = [:]
        for copy in try members[index].copies(as: Machine.self) {
            let id = MemberID<Machine.SystemModel>(number: copy.number)
            models[id] = try read(id, copy.machine)
        }
        return models
    }

    /// A surviving door keeps the same subject. Only insertions require
    /// installing a receiver, including a replacement under a reused id.
    public func storedCopies<Member: SystemMemberModel & Model>(
        _ index: Int, as type: _CheckedSubject<Member>.Type, _ doors: LinkedCopies<Member>, bindings: [SystemLinkReference] = []
    ) throws -> SystemMemberState where _CheckedSubject<Member>: UnconfiguredSystemMemberMachine {
        guard members.isEmpty || members.indices.contains(index) else { throw SystemMachineError.memberMismatch }
        return try SystemMemberState(copies: doors.doors.map { id, door in
            let machine: _CheckedSubject<Member>
            switch door.binding {
            case .bound(let driver, let child):
                machine = try LinkedDoor.subject(driver, child: child)
                return SystemMemberCopy(number: id.number, machine: machine, driver: driver)
            case .fresh(let member):
                machine = members.isEmpty
                    ? try project(index, copy: id.number, as: type, member)
                    : try install(member, as: type, at: index, bindings: bindings)
            case .required: throw SystemMachineError.memberMismatch
            }
            return SystemMemberCopy(number: id.number, machine: machine)
        })
    }

    public func storedCopies<Machine: UnconfiguredSystemMemberMachine>(
        _ index: Int, as _: Machine.Type, _ models: [MemberID<Machine.SystemModel>: Machine.SystemModel],
        bindings: [SystemLinkReference] = []
    ) throws -> SystemMemberState {
        if members.isEmpty {
            return SystemMemberState(copies: try models.map { id, model in
                SystemMemberCopy(number: id.number, machine: try project(index, copy: id.number, as: Machine.self, model))
            })
        }
        guard members.indices.contains(index) else { throw SystemMachineError.memberMismatch }
        let before = Dictionary(uniqueKeysWithValues: try members[index].copies(as: Machine.self).map { ($0.number, $0.machine) })
        return SystemMemberState(copies: try models.map { id, model in
            let machine = try before[id.number]?._systemStored(model)
                ?? install(model, as: Machine.self, at: index, bindings: bindings)
            return SystemMemberCopy(number: id.number, machine: machine)
        })
    }
}

/// The ids of a dictionary member's copies in order: the order in which the model's `@Outputs` method takes what each
/// copy said in one access.
@_documentation(visibility: internal)
public func _sortedCopyIDs<Model>(_ ids: Dictionary<MemberID<Model>, Model>.Keys) -> [MemberID<Model>] {
    ids.sorted { $0.number < $1.number }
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
    let request: TransitionEffectObservation
}

/// What one step of a system does to its boxes: the boxes after it, and the requests they made, in order. A member's
/// step changes the member; a step of an own action changes the own part and the members it read or called.
struct SystemBoxStep: Sendable {
    /// Physical publications made inside a member before the holder routes its requests.
    var posts: [_WirePost] = []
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
        requests = step.requests.map { SystemBoxRequest(box: box, request: $0) }
    }
}

enum SystemBoxEvent {
    case attempt, capacityRejected
    /// Provenance belongs to this occurrence, not the boxes that settlement routes.
    case step(SystemBoxStep, branch: NativeBranchYield? = nil,
              taken: [HandlerInvocation] = [], nested: [Int: TurnReceipt] = [:])
}

typealias SystemBoxVisitor = (SystemBoxEvent) throws -> Void

/// Consume effects at the holder boundary once. An answer follows all emissions from the same binding.
extension MachineStep where M: SystemMemberMachine {
    func boxResult(_ box: Int, unbinding bind: (@Sendable (inout M, ServiceCalls?) throws -> Void)?,
                   replacing: (M, [TransitionEffectObservation]) -> SystemMemberStep) throws -> SystemBoxEvent {
        var stripped = try memberResult()
        try bind?(&stripped.member, nil)
        let step = SystemBoxStep(box: box, replacing(stripped.member, stripped.requests))
        return .step(step, branch: branch, nested: receipt.map { [box: $0] } ?? [:])
    }

    func memberResult() throws -> (member: M, requests: [TransitionEffectObservation]) {
        var requests = outputs
        if let reply { requests.append(reply) }
        return (try successor._systemStep().member, requests)
    }
}

extension SystemMemberMachine {
    fileprivate func visitInputBox(_ action: Action, box: Int, services: ServiceCalls?,
                                   replacing: (Self, [TransitionEffectObservation]) -> SystemMemberStep,
                                   _ visit: SystemBoxVisitor) throws {
        do {
            let bind = try services?.binding(for: Self.self)
            var source = self
            try bind?(&source, services)
            try source._visitSystemInput(action, services: services) { event in
                switch event {
                case .attempt: try visit(.attempt)
                case .capacityRejected: try visit(.capacityRejected)
                case .step(let step): try visit(step.boxResult(box, unbinding: bind, replacing: replacing))
                }
                return true
            }
        } catch let failure as MachineActionEvaluationFailure<Action> {
            // The input's public name is supplied by its passthrough or delivery.
            throw failure.reason
        }
    }

    fileprivate func visitTurn<A: Hashable & Sendable>(
        _ number: Int, box: Int, for selected: Action?, services: ServiceCalls?, as lift: (Action) -> A,
        replacing: (Self, [TransitionEffectObservation]) -> SystemMemberStep,
        _ visit: (A, SystemBoxEvent) throws -> Void
    ) throws {
        do {
            let bind = try services?.binding(for: Self.self)
            var source = self
            try bind?(&source, services)
            try source._visitSystemInside(number, for: selected, services: services) { event in
                switch event {
                case .attempt(let name): try visit(lift(name), .attempt)
                case .capacityRejected(let name): try visit(lift(name), .capacityRejected)
                case .step(let step):
                    try visit(lift(step.action), step.boxResult(box, unbinding: bind, replacing: replacing))
                }
                return true
            }
        } catch let error as MachineActionEvaluationFailure<Action> {
            throw MachineActionEvaluationFailure(action: lift(error.action), reason: error.reason)
        }
    }
}

/// One box of a system: lift a member turn into the holder's concrete site.
public struct SystemMember<Spec: SystemSpecification>: Sendable {
    typealias TemporalPredicate = @Sendable (SystemSnapshot, SystemSnapshot) throws -> Bool

    let role: String
    let checksDeadlock: Bool
    let hasProcess: Bool
    /// The formal name of each of the member's actions, by the name its author wrote.
    let inputNames: [String: String]
    /// The member's claims, as the system names them.
    let properties: [Spec.Property]
    let invariantProperties: [Spec.Property]
    let reachabilityProperties: [Spec.Property]
    let formalPropertyNames: [Spec.Property: String]
    let propertyDisplayNames: [Spec.Property: String]
    /// The member's claims by their Swift names under its role: `phone.paired`.
    let claimSwiftNames: [Spec.Property: String]
    /// The member's starts, for the Configuration of the model holding it.
    let initial: @Sendable (Spec.Configuration, inout _FixedConfiguration?) throws -> [SystemMemberState]
    let violated: @Sendable (SystemMemberState, Set<Spec.Property>, Int) throws -> [Spec.Property]
    let reached: @Sendable (SystemMemberState, Set<Spec.Property>) throws -> [Spec.Property]
    let holdsConstraints: @Sendable (SystemMemberState) throws -> Bool
    let stateConstraintNames: [String]
    let actionConstraintNames: [String]
    let allowsStep: (@Sendable (SystemMemberState, SystemMemberState) throws -> Bool)?
    let temporal: @Sendable (SystemMemberState, Set<Spec.Property>, Int) throws
        -> [Spec.Property: TemporalCondition<_TemporalPredicate<SystemSnapshot>>]
    /// The ids of the member's claims made once for each id, as a report shows them.
    let temporalIds: @Sendable (SystemMemberState, Set<Spec.Property>) throws -> [Spec.Property: [String]]
    let fairness: @Sendable (SystemMemberState, Int) throws -> [MachineFairnessCondition<SystemSnapshot, Spec.Action>]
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
        SystemMemberState, Int, Int, Spec.Action?, ServiceCalls?, (Spec.Action, SystemBoxEvent) throws -> Void
    ) throws -> Void

    /// The system's actions for the member's actions that may be inside steps. None for a member without inside steps.
    let candidates: @Sendable (SystemMemberState) throws -> [Spec.Action]
    /// The call of the system's action that is an inside step of the member: the member's call under its role.
    let formalCall: @Sendable (SystemMemberState, Spec.Action) throws -> FormalActionCall?
    /// Whether the member is idle at its state.
    let idle: @Sendable (SystemMemberState) throws -> Bool
    /// Whether the member is a `@Linked`: it runs on its own, so its inside steps and the deliveries on the wires that
    /// touch it are in flight.
    let isLinked: Bool
    /// The member's own inside steps that the actors of its `@Linked` members take, one set for each, at any depth.
    var linkedRunners: [Set<Int>] { readLinkedRunners() }
    private let readLinkedRunners: @Sendable () -> [Set<Int>]
    /// The member's own inside steps that deliver its `@Linked` members' outputs to its `@Outputs` methods.
    var answerSteps: Set<Int> { readAnswerSteps() }
    private let readAnswerSteps: @Sendable () -> Set<Int>
    /// The member after requests made inside it by an own action of the model holding it, and what leaves it.
    let absorbing: @Sendable (
        SystemMemberState, [_AuthoredRequest],
        (SystemMemberState?, [TransitionEffectObservation], [_WirePost]) throws -> Void
    ) throws -> Void
    /// Whether the member is a dictionary of copies of one model, keyed by `MemberID`.
    let isCopies: Bool
    /// Whether the member's share of the system's steps and wires is the same in every state: no copies here or in
    /// any member it holds.
    let hasFixedShape: Bool
    let provider: (any LinkedProvider.Type)?
    /// A supplied port leaves its transport with the enclosing owner.
    var hasTransport: Bool { isLinked || provider?.hasTransport == true }
    /// Starts of a new, addressed machine, before the owning dictionary stores it.
    let copyStarts: (@Sendable () throws -> [SystemMemberState])?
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
        isCopies = true
        hasFixedShape = false
        provider = Machine.self as? any LinkedProvider.Type
        // Defer the lookup until after Spec.members has finished initialization.
        // Each use site supplies exactly this role's required links, independent of
        // any enclosing initialization or TaskLocal active during a query.
        @Sendable func starts() throws -> [Machine] {
            guard let index = Spec.members.firstIndex(where: { $0.role == role }) else {
                throw SystemMachineError.memberMismatch
            }
            let supplied = Set(Spec._bindings.filter { $0.box == index }.map(\.requirement))
            let context = SystemLinkReference.Start(supplied: supplied, pools: SystemLinkReference.enclosing?.pools ?? MemberIDPools.current)
            return try SystemLinkReference.$enclosing.withValue(context) { try Machine.initialMachines() }
        }
        copyStarts = { try starts().map { SystemMemberState($0) } }
        copyRoles = [(role: role, model: ObjectIdentifier(Machine.SystemModel.self))]
        isLinked = linked
        readInsideStepCount = { Machine._systemInsideStepCount }
        readLinkedRunners = { [] }
        readAnswerSteps = { [] }
        properties = Machine.Property.allCases.map(property)
        invariantProperties = Machine.invariantProperties.map(property)
        reachabilityProperties = Machine.reachabilityProperties.map(property)
        var formalNames: [Spec.Property: String] = [:], displayNames: [Spec.Property: String] = [:]
        var swiftNames: [Spec.Property: String] = [:]
        var claims: [Spec.Property: Machine.Property] = [:]
        for claim in Machine.Property.allCases {
            let formal = Machine.formalPropertyNames[claim] ?? String(describing: claim)
            formalNames[property(claim)] = SystemFormalNames.stepName(role: role, label: formal)
            displayNames[property(claim)] = role + "." + (Machine.propertyDisplayNames[claim] ?? formal)
            if let swiftName = Machine.claimSwiftNames[claim] { swiftNames[property(claim)] = role + "." + swiftName }
            claims[property(claim)] = claim
        }
        formalPropertyNames = formalNames
        propertyDisplayNames = displayNames
        claimSwiftNames = swiftNames
        let memberClaims = claims
        @Sendable func own(_ checking: Set<Spec.Property>) -> Set<Machine.Property> {
            Set(checking.compactMap { memberClaims[$0] })
        }
        /// A copy's name in a report: the member's role and the copy's id, `devices[Device1]`.
        @Sendable func path(_ number: Int) -> String {
            role + "[" + MemberID<Machine.SystemModel>(number: number).description + "]"
        }
        initial = { _, _ in
            // The empty dictionary still declares the type the holder can insert.
            try Machine._requireOwnedCopyStart(role: role)
            if !SystemLinkReference.supplied.isEmpty { _ = try starts() }
            return [SystemMemberState(copies: [])]
        }
        violated = { state, checking, level in
            let selected = own(checking)
            guard !selected.isEmpty else { return [] }
            var violated: Set<Machine.Property> = []
            for copy in try state.copies(as: Machine.self) {
                violated.formUnion(try copy.machine.violatedInvariants(checking: selected, atLevel: level))
            }
            return Machine.Property.allCases.filter(violated.contains).map(property)
        }
        reached = { state, checking in
            let selected = own(checking)
            guard !selected.isEmpty else { return [] }
            var reached: Set<Machine.Property> = []
            for copy in try state.copies(as: Machine.self) {
                reached.formUnion(try copy.machine.matchedReachabilityProperties(checking: selected))
            }
            return Machine.Property.allCases.filter(reached.contains).map(property)
        }
        stateConstraintNames = Machine.stateConstraintNames.map { SystemFormalNames.stepName(role: role, label: $0) }
        actionConstraintNames = Machine.actionConstraintNames.map { SystemFormalNames.stepName(role: role, label: $0) }
        if Machine.hasActionConstraint {
            allowsStep = { before, after in
                // The two rosters are sorted by ID. Only a surviving copy has a pair of endpoints.
                var next = 0
                for old in before.copies {
                    while next < after.copies.count && after.copies[next].number < old.number { next += 1 }
                    guard next < after.copies.count else { break }
                    guard old.number == after.copies[next].number else { continue }
                    guard let source = old.machine as? Machine, let target = after.copies[next].machine as? Machine else {
                        throw SystemMachineError.memberMismatch
                    }
                    if try !source.satisfiesActionConstraint(to: target) { return false }
                    next += 1
                }
                return true
            }
        } else {
            allowsStep = nil
        }
        holdsConstraints = { state in
            try state.copies(as: Machine.self).allSatisfy {
                try $0.machine.satisfiesStateConstraint()
            }
        }
        temporal = { _, checking, _ in
            let selected = own(checking)
            guard try selected.isEmpty || (starts().first?._temporalBindings(checking: selected).isEmpty ?? true) else {
                throw SystemMachineError.copiesNotBuilt(role, "temporal claims of copies")
            }
            return [:]
        }
        temporalIds = { _, _ in [:] }
        // A fair turn of one copy does not discharge another copy's obligation.
        fairness = { state, index in
            guard Machine._systemInsideStepCount > 0 else { return [] }
            guard let template = try state.copies(as: Machine.self).first?.machine ?? starts().first else { return [] }
            let conditions = try template.fairnessConditions()
            return _memberIDPool(MemberID<Machine.SystemModel>.self).flatMap { id in
                conditions.map { condition -> MachineFairnessCondition<SystemSnapshot, Spec.Action> in
                    let matches = condition.matches
                    // Without a projection of its own, a step makes progress when it changes any variable of the
                    // system, as the export's WF_vars says: its queues and the other members count too.
                    let changes = condition.changes.map { projected -> @Sendable (SystemSnapshot, SystemSnapshot) throws -> Bool in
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
            let copies = try state.copies(as: Machine.self)
            if layout != .flat {
                var values: [TLAValue: TLAValue] = [:]
                for copy in copies {
                    let key = MemberID<Machine.SystemModel>(number: copy.number).tlaValue
                    values[key] = try copy.machine.exportedRecord()
                }
                return [try layout.entry(role, value: .function(values))]
            }
            let template = try copies.first?.machine ?? starts().first
            let fieldOrder = try template.map { try $0.formalProjection(of: $0.snapshot).entries.map(\.token.description) } ?? []
            var fields: [String: [TLAValue: TLAValue]] = [:]
            for name in fieldOrder { fields[name] = [:] }
            for copy in copies {
                let key = MemberID<Machine.SystemModel>(number: copy.number).tlaValue
                for entry in try copy.machine.formalProjection(of: copy.machine.snapshot).entries {
                    fields[entry.token.description, default: [:]][key] = entry.value
                }
            }
            return try fieldOrder.map { field in
                let name = SystemFormalNames.variableName(role: role, field: field)
                guard let token = TLAStateProjection.Token(validating: name) else {
                    throw TLAStateProjectionDiagnostic.invalidKey(path: name)
                }
                return TLAStateProjection.Entry(token: token, value: .function(fields[field] ?? [:]))
            }
        }
        describe = { state, prefix in
            let copies = try state.copies(as: Machine.self)
            guard !copies.isEmpty else { return [prefix + role + ": [:]"] }
            return try copies.flatMap { try $0.machine._systemDescription(at: prefix + path($0.number)) }
        }
        fields = { state in
            try state.copies(as: Machine.self).flatMap { copy in
                try copy.machine.describeFieldsForReport(copy.machine.snapshot).map {
                    (name: path(copy.number) + "." + $0.name, value: $0.value)
                }
            }
        }
        inside = { state, box, number, selected, services, visit in
            let count = Machine._systemInsideStepCount
            guard count > 0, number > 0 else { return }
            let index = (number - 1) / count
            guard state.copies.indices.contains(index), let machine = state.copies[index].machine as? Machine else { return }
            let id = MemberID<Machine.SystemModel>(number: state.copies[index].number)
            let turn = selected.flatMap(memberAction)
            guard selected == nil || turn?.0 == id else { return }
            try machine.visitTurn((number - 1) % count + 1, box: box, for: turn?.1, services: services, as: { action(id, $0) },
                                  replacing: { state.replacing(index, with: $0, requests: $1) }, visit)
        }
        candidates = { state in
            guard Machine._systemInsideStepCount > 0 else { return [] }
            return try state.copies(as: Machine.self).flatMap { copy in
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
        idle = { state in try state.copies(as: Machine.self).allSatisfy { try $0.machine.isIdle } }
        // A copy may have a link supplied by the holder. A sparse dictionary
        // is keyed by the stable MemberID, never by its iteration position.
        absorbing = { state, made, visit in
            let copies = try state.copies(as: Machine.self)
            var inside: [Int: [_AuthoredRequest]] = [:]
            for request in made {
                guard let number = request.callerCopy,
                      let place = copies.firstIndex(where: { $0.number == number }) else {
                    throw SystemMachineError.requestInsideWiredMember
                }
                inside[place, default: []].append(.init(owner: request.owner, output: request.output))
            }
            var forwarded: [TransitionEffectObservation] = []
            var posts: [_WirePost] = []
            var machines = copies.map(\.machine)
            for place in inside.keys.sorted() {
                let requests = inside[place]!
                var next: Machine?
                try machines[place]._systemAbsorbing(requests) { member, outputs, published in
                    posts += published.map { $0.under(path(copies[place].number)) }
                    guard next == nil, let member,
                          outputs.allSatisfy(LinkedDoorSend.isDoorMessage) else {
                        throw SystemMachineError.copiesNotBuilt(role, "outputs of a model held inside a copy")
                    }
                    // Route each supplied requirement through its actual holder
                    // binding. The same address as a copy's independent turn.
                    for var output in outputs {
                        output.copyNumber = copies[place].number
                        forwarded.append(output)
                    }
                    next = member
                }
                guard let next else { throw SystemMachineError.copiesNotBuilt(role, "outputs of a model held inside a copy") }
                machines[place] = next
            }
            try visit(SystemMemberState(copies: zip(copies, machines).map {
                SystemMemberCopy(number: $0.number, machine: $1)
            }), forwarded, posts)
        }
    }

    /// The box `role` whose machine is `Machine`. `action` and `memberAction` name the box's inside steps in the system
    /// (the case of the system's `Action`) and take them back; `property` names the box's claims in the system (the
    /// case of the system's `Property`). The box's actions are inputs of the system only through its `Passthrough`
    /// lines.
    public init<Machine: UnconfiguredSystemMemberMachine>(
        _: Machine.Type, role: String, linked: Bool = false,
        action: @escaping @Sendable (Machine.Action) -> Spec.Action,
        memberAction: @escaping @Sendable (Spec.Action) -> Machine.Action?,
        property: @escaping @Sendable (Machine.Property) -> Spec.Property
    ) {
        self.init(Machine.self, role: role, starts: { _, checking in try Machine._memberStarts(checking: &checking) }, linked: linked,
            action: action, memberAction: memberAction, property: property)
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
        self.init(Machine.self, role: role, starts: { settings, checking in
                try Machine._memberStarts(configuration: configuration(settings), checking: &checking)
            },
            linked: linked, action: action, memberAction: memberAction, property: property)
    }

    private init<Machine: SystemMemberMachine>(
        _: Machine.Type, role: String,
        starts: @escaping @Sendable (Spec.Configuration, inout _FixedConfiguration?) throws -> [Machine], linked: Bool,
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
        isCopies = false
        hasFixedShape = (Machine.self as? any ScheduledSystem.Type)?.hasFixedShape ?? true
        provider = Machine.self as? any LinkedProvider.Type
        copyStarts = nil
        // Named by their path from this box: `kitchen.cooks` for the copies `cooks` of the member `kitchen`.
        copyRoles = Machine._systemCopyRoles.map { (role: role + "." + $0.role, model: $0.model) }
        readLinkedRunners = { Machine._systemLinkedRunners }
        readAnswerSteps = { Machine._systemAnswerSteps }
        absorbing = { state, made, visit in
            try state.machine(as: Machine.self)._systemAbsorbing(made) { member, outputs, posts in
                try visit(member.map { SystemMemberState($0) }, outputs, posts.map { $0.under(role) })
            }
        }
        properties = Machine.Property.allCases.map(property)
        invariantProperties = Machine.invariantProperties.map(property)
        reachabilityProperties = Machine.reachabilityProperties.map(property)
        var formalNames: [Spec.Property: String] = [:], displayNames: [Spec.Property: String] = [:]
        var swiftNames: [Spec.Property: String] = [:]
        var claims: [Spec.Property: Machine.Property] = [:]
        for claim in Machine.Property.allCases {
            let formal = Machine.formalPropertyNames[claim] ?? String(describing: claim)
            formalNames[property(claim)] = SystemFormalNames.stepName(role: role, label: formal)
            displayNames[property(claim)] = role + "." + (Machine.propertyDisplayNames[claim] ?? formal)
            if let swiftName = Machine.claimSwiftNames[claim] { swiftNames[property(claim)] = role + "." + swiftName }
            claims[property(claim)] = claim
        }
        formalPropertyNames = formalNames
        propertyDisplayNames = displayNames
        claimSwiftNames = swiftNames
        let memberClaims = claims
        @Sendable func own(_ checking: Set<Spec.Property>) -> Set<Machine.Property> {
            Set(checking.compactMap { memberClaims[$0] })
        }
        initial = { configuration, checking in
            let alternatives = try starts(configuration, &checking)
            try checking?.checkLeaf(alternatives)
            return try alternatives.map { SystemMemberState(try $0._systemStep().member) }
        }
        violated = { state, checking, level in
            let selected = own(checking)
            guard !selected.isEmpty else { return [] }
            return try state.machine(as: Machine.self).violatedInvariants(checking: selected, atLevel: level).map(property)
        }
        reached = { state, checking in
            let selected = own(checking)
            guard !selected.isEmpty else { return [] }
            return try state.machine(as: Machine.self).matchedReachabilityProperties(checking: selected).map(property)
        }
        stateConstraintNames = Machine.stateConstraintNames.map { SystemFormalNames.stepName(role: role, label: $0) }
        actionConstraintNames = Machine.actionConstraintNames.map { SystemFormalNames.stepName(role: role, label: $0) }
        if Machine.hasActionConstraint {
            allowsStep = { before, after in
                try before.machine(as: Machine.self).satisfiesActionConstraint(to: after.machine(as: Machine.self))
            }
        } else {
            allowsStep = nil
        }
        holdsConstraints = { state in
            let machine = try state.machine(as: Machine.self)
            return try machine.satisfiesStateConstraint()
        }
        temporal = { state, checking, index in
            let selected = own(checking)
            guard !selected.isEmpty else { return [:] }
            var result: [Spec.Property: TemporalCondition<_TemporalPredicate<SystemSnapshot>>] = [:]
            for (claim, condition) in try state.machine(as: Machine.self)._temporalBindings(checking: selected) {
                result[property(claim)] = condition.map { leaf -> _TemporalPredicate<SystemSnapshot> in
                    leaf.project { start, end in
                        (try start.members[index].machine(as: Machine.self).snapshot,
                         try end.members[index].machine(as: Machine.self).snapshot)
                    }
                }
            }
            return result
        }
        temporalIds = { state, checking in
            let ids = try state.machine(as: Machine.self).temporalPropertyIds(checking: own(checking))
            return Dictionary(ids.map { (property($0.key), $0.value) }) { first, _ in first }
        }
        fairness = { state, index in
            typealias Condition = MachineFairnessCondition<SystemSnapshot, Spec.Action>
            /// The member's action that the system's action takes: one of the member's inside steps, or the action
            /// the system's action passes through.
            @Sendable func memberStep(_ selected: Spec.Action) -> Machine.Action? {
                if let inside = memberAction(selected) { return inside }
                return Spec.passthroughs.lazy.filter { $0.member == index }
                    .compactMap { $0.input?.memberAction(selected) as? Machine.Action }.first
            }
            return try state.machine(as: Machine.self).fairnessConditions().map { condition -> Condition in
                let matches = condition.matches
                // Without a projection of its own, a step makes progress when it changes any variable of the system,
                // as the export's WF_vars says: an owned member or a queued output counts as well as this member.
                let changes = condition.changes.map { projected -> TemporalPredicate in
                    { current, next in
                        try projected(current.members[index].machine(as: Machine.self).snapshot,
                            next.members[index].machine(as: Machine.self).snapshot)
                    }
                }
                return (name: role + "." + condition.name, isStrong: condition.isStrong,
                    matches: { memberStep($0).map(matches) ?? false }, changes: changes)
            }
        }
        projection = { state, layout in
            let machine = try state.machine(as: Machine.self)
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
            try state.machine(as: Machine.self)._systemDescription(at: prefix + role)
        }
        fields = { state in
            let machine = try state.machine(as: Machine.self)
            return try machine.describeFieldsForReport(machine.snapshot).map { (name: role + "." + $0.name, value: $0.value) }
        }
        inside = { state, box, number, selected, services, visit in
            let turn = selected.flatMap(memberAction)
            guard selected == nil || turn != nil else { return }
            let machine = try state.machine(as: Machine.self)
            try machine.visitTurn(number, box: box, for: turn, services: services, as: action, replacing: {
                SystemMemberStep(member: SystemMemberState($0), requests: $1)
            }, visit)
        }
        candidates = { state in
            guard Machine._systemInsideStepCount > 0 || !Machine._systemCopyRoles.isEmpty else { return [] }
            return try state.machine(as: Machine.self).actionCandidates().map(action)
        }
        formalCall = { state, selected in
            guard let candidate = memberAction(selected) else { return nil }
            let call = try state.machine(as: Machine.self).formalCall(for: candidate)
            return FormalActionCall(name: SystemFormalNames.stepName(role: role, label: call.name), arguments: call.arguments)
        }
        idle = { state in
            try state.machine(as: Machine.self).isIdle
        }
    }
}

/// A refusal check asks only for the first successful authored binding.
/// Stop after assertions and synchronous handlers, before storing or routing.
enum ReceiverDemand {
    case acceptance
    /// Nil means this receiver has no publication wire.
    case delivery(dropping: Set<String>?)

    enum Accepted: Error { case front }

    func accepted() throws {
        if case .acceptance = self { throw Accepted.front }
    }
}

/// The wire slot is an index into the same mounted roster that delivery
/// visits. The checked declaration has at most one FIFO in each direction
/// per role and copy. A supplied port names its owner's existing inbox.
struct SystemRoutes<Spec: SystemSpecification>: Sendable {
    private enum Port: Hashable {
        case inbox(String, Int?)
        case receiver(Int, Int?)
    }

    private struct Origin: Hashable {
        let box: Int
        let effect: String
    }

    private var slots: [Port: Int] = [:]
    private var references: [Int: [String: SystemLinkReference]] = [:]
    private var outputs: [Origin: Int] = [:]
    private let passthroughs = Spec.passthroughs
    private let forwarded = Set(Spec._requirements.map(LinkedDoorSend.effectName))
    private(set) var wires: [SystemWire<Spec>] = []

    init(_ members: [SystemMemberState]) {
        for binding in Spec._bindings {
            let key = LinkedDoorSend.effectName(binding.requirement)
            if references[binding.box]?[key] == nil { references[binding.box, default: [:]][key] = binding }
        }
        for (index, line) in passthroughs.enumerated() {
            guard let effect = line.effect else { continue }
            let key = Origin(box: line.member, effect: effect)
            if outputs[key] == nil { outputs[key] = index + 1 }
        }
        bind(members)
    }

    mutating func bind(_ members: [SystemMemberState]) {
        slots = [:]
        wires = SystemMachine<Spec>.wires(for: members) { index, wire in
            // Either direction installs the same Driver. Prefer the
            // publication side so a receiver lookup also locates its outbox.
            let receiver = Port.receiver(wire.linkedMember, wire.copyNumber)
            if let effect = wire.carried {
                slots[.inbox(effect, wire.copyNumber)] = index
                if slots[receiver] == nil { slots[receiver] = index }
            } else {
                slots[receiver] = index
            }
        }
    }

    func binding(from box: Int, effect: String) -> SystemLinkReference? {
        references[box]?[effect]
    }

    func hasBindings(for box: Int) -> Bool { references[box] != nil }

    func forwards(_ effect: String) -> Bool { forwarded.contains(effect) }

    func receiver(for box: Int, copy: Int?) -> SystemWire<Spec>? {
        slots[.receiver(box, copy)].map { wires[$0] }
    }

    func outbox(for box: Int, copy: Int?) -> Int? {
        guard let index = slots[.receiver(box, copy)], wires[index].carried == nil else { return nil }
        return index
    }

    func destination(of request: TransitionEffectObservation, from box: Int, sender: Int, owner: Int) -> Int {
        let effect = request.baseName
        let slot = sender == owner ? slots[.inbox(effect, request.copyNumber)] : outbox(for: sender, copy: request.copyNumber)
        let wire = slot.flatMap { wires[$0].carries(effect) ? $0 + 1 : nil }
        return SystemScheduling.requestRoute(wire: wire ?? 0, passthrough: outputs[Origin(box: box, effect: effect)] ?? 0)
    }

    func output(_ destination: Int) -> String { passthroughs[-destination - 1].name }
}

/// One wire of a system: an effect of one member arrives as an action of a member.
public struct SystemWire<Spec: SystemSpecification>: Sendable {
    var declaration = 0
    private typealias Make = @Sendable (Int) -> any WireMailbox
    typealias Post = @Sendable (any PhysicalDriver, TransitionEffectObservation) throws -> any PhysicalDriver
    typealias Install = @Sendable (any SystemMemberMachine, Int, Int) throws -> any PhysicalDriver
    private typealias Label = @Sendable (any WireMailbox, Int, Int, LinkedLeases) throws -> TransitionEffectObservation
    private typealias Deliver = @Sendable (Self, SystemModels, any PhysicalDriver, ReceiverDemand,
                                          ServiceCalls?, SystemBoxVisitor) throws -> Void

    private let make: Make
    let post: Post
    let install: Install
    private let label: Label
    private let deliver: Deliver

    /// A receiver process may also publish without taking an input.
    /// Both paths use the same typed outbox, including directed results.
    private static func publications<M: Model>(
        of _: M.Type, reply: @escaping @Sendable (M.StepReply, String?, Bool) throws -> TransitionEffectObservation?,
        receive: (@Sendable (SystemModels, M.Output, ReceiverDemand, ServiceCalls?, SystemBoxVisitor) throws -> Void)? = nil
    ) -> (Make, Post, Label, Deliver) {
        typealias Outbox = Mailbox<Driver<M>.Publication>
        let make: Make = { Outbox(capacity: $0) }
        let post: Post = { physical, message in
            guard var driver = physical as? Driver<M>, message.address == nil,
                  driver.receiver._swiftTLAOutputs._said.isEmpty else { throw SystemMachineError.memberMismatch }
            let event = try message.value(as: M.Output.self)
            driver._swiftTLAWith_receiver { $0._swiftTLAOutputs._said.append(event) }
            return driver
        }
        let label: Label = { queue, index, endpoint, leases in
            guard let outbox = queue as? Outbox else { throw SystemMachineError.memberMismatch }
            switch outbox.pending[index] {
            case .event(let event): return M._Outputs._observation(event)
            case .reply(let ticket, let value):
                let call = try leases.call(at: endpoint, ticket: ticket)
                guard let address = leases.completion(call), var message = try reply(value, address.operation, true)
                else { throw SystemMachineError.memberMismatch }
                message.lease = call
                message.address = address
                return message
            }
        }
        let deliver: Deliver = { wire, models, physical, demand, services, visit in
            guard var driver = physical as? Driver<M> else { throw SystemMachineError.memberMismatch }
            let publication: Driver<M>.Publication
            switch demand {
            case .acceptance:
                guard let first = driver.outbox.pending.first else { throw SystemMachineError.memberMismatch }
                publication = first
            case .delivery:
                // Only the candidate drains. Every handler still reserves
                // against the pre-state and refusal leaves the FIFO intact.
                publication = try driver.drain()
            }
            switch publication {
            case .event(let output):
                guard let receive else { throw SystemMachineError.memberMismatch }
                try receive(models, output, demand, services) { event in
                    guard case .step(var step, let branch, let taken, let nested) = event else { return try visit(event) }
                    step.driver = driver
                    try visit(.step(step, branch: branch, taken: taken, nested: nested))
                }
            case .reply(let ticket, let value):
                var step = try wire.answer(models, ticket: ticket, value: value)
                try demand.accepted()
                step.driver = driver
                try visit(.step(step))
            }
        }
        return (make, post, label, deliver)
    }

    /// Opposite FIFO of this physical receiver, if it has both directions.
    var counterpart: Int?

    func empty() -> any WireMailbox { make(capacity) }

    func start(_ subject: any SystemMemberMachine, with wires: [Self]) throws -> any PhysicalDriver {
        let other = counterpart.map { wires[$0].capacity } ?? 0
        return try carried == nil ? install(subject, other, capacity) : install(subject, capacity, other)
    }

    func read(_ queue: any WireMailbox, _ index: Int, _ leases: LinkedLeases) throws -> TransitionEffectObservation {
        try label(queue, index, endpoint, leases)
    }

    /// The outbox of this handler in its owner's checked physical turn row.
    private(set) var outputPort: Int?
    /// The statically bound destination. Copy addresses resolve in the individual request.
    private(set) var port: Int?
    var copyNumber: Int?
    var copyValue: TLAValue?
    var bind: (@Sendable (Int) -> Self)?

    /// Bind the declaration to the id, including the typed delivery action and handler.
    public static func copies<Model>(_ model: Model.Type, _ make: @escaping @Sendable (MemberID<Model>) -> Self) -> Self {
        var template = make(.defaultValue)
        template.bind = { number in
            let id = MemberID<Model>(number: number)
            var wire = make(id)
            wire.copyNumber = number
            wire.copyValue = id.tlaValue
            return wire
        }
        return template
    }

    func path(in members: [SystemMember<Spec>]) -> String {
        members[linkedMember].role + (copyValue.map { "[\($0)]" } ?? "")
    }

    let sender: Int
    /// The effect the wire carries, or `nil` for the wire to an `@Outputs` method, which carries every output.
    let carried: String?
    /// A typed output handler, absent on requests and reply-only wires.
    private(set) var handlerName: String?
    /// The effect's name, or `outputs` for the wire to an `@Outputs` method: the name of the wire's step and queue.
    var effect: String { carried ?? Self.outputsName }
    static var outputsName: String { "outputs" }
    /// The outputs the wire to an `@Outputs` method does not carry: its switch only breaks for them.
    let dropped: Set<String>
    /// Whether the wire carries the effect `name` of its sender. An output no wire carries is dropped.
    func carries(_ name: String) -> Bool { carried.map { $0 == name } ?? !dropped.contains(name) }
    /// Each wire connects a linked member with its parent. The parent may have no stored box.
    let linkedMember: Int

    /// A declaration and concrete copy determine the physical endpoint.
    /// The order of live copies and aliases has no bearing on the identity.
    var endpoint: Int {
        get throws {
            guard let copyNumber else { return linkedMember }
            let (base, overflow) = copyNumber.multipliedReportingOverflow(by: Spec.members.count)
            guard !overflow, copyNumber > 0, base <= Int.max - linkedMember else { throw SystemMachineError.memberMismatch }
            return base + linkedMember
        }
    }

    func senderRole(in members: [SystemMember<Spec>]) -> String { carried == nil ? path(in: members) : "self" }
    func receiverRole(in members: [SystemMember<Spec>]) -> String { carried == nil ? "self" : path(in: members) }

    /// The number of messages the wire's queue holds: its `capacity:`, or 1.
    let capacity: Int
    let delivery: Spec.Action

    /// A reply follows the exact path reserved by its caller. The receiver
    /// might have been removed while the request was waiting to be served.
    private func answer(_ models: SystemModels, ticket: Int, value: any Sendable) throws -> SystemBoxStep {
        let call = try models.leases.call(at: endpoint, ticket: ticket)
        var step: SystemBoxStep
        var leases = models.leases
        let receipt = try leases.consume(call)
        switch receipt.disposition {
        case .invalid: throw SystemMachineError.memberMismatch
        case .retire: step = SystemBoxStep(members: [], requests: [])
        case .resume:
            step = try SystemMachine<Spec>.returnStep(value, to: receipt.value, through: call.caller.path[...], models: models)
        }
        step.acknowledged = leases
        return step
    }

    func visitReceiver(_ models: SystemModels, demand: ReceiverDemand,
                       services: ServiceCalls? = nil, _ visit: SystemBoxVisitor) throws {
        let member = models.members[linkedMember]
        guard let driver = member.driver(for: copyNumber) else { throw SystemMachineError.memberMismatch }
        try deliver(self, models, driver, demand, services, visit)
    }

    @_documentation(visibility: internal)
    public init<M: Model>(returningFrom sender: Int, capacity: Int, delivery: Spec.Action, receiver: M.Type,
                          reply: @escaping @Sendable (M.StepReply, String?, Bool) throws -> TransitionEffectObservation?) {
        self.sender = sender
        carried = nil
        dropped = []
        linkedMember = sender
        self.capacity = capacity
        self.delivery = delivery
        install = Driver<M>.install
        (make, post, label, deliver) = Self.publications(of: receiver, reply: reply)
    }

    /// The wire from the holder to the `@Linked` member at `receiver`, which its `$member.send(_:)`
    /// calls fill: each message names one of the member's actions and its values, and its delivery is that action.
    public init<Receiver: SystemMemberMachine, M: Model>(
        sendingTo receiver: Int, _: Receiver.Type, from sender: Int, role: String, port: Int, capacity: Int,
        copy: MemberID<Receiver.SystemModel>? = nil, delivery: Spec.Action,
        receiver _: M.Type,
        input: @escaping @Sendable (Receiver.Action) throws -> M.StepInput,
        action: @escaping @Sendable (M.StepInput) throws -> Receiver.Action,
        admits: @escaping @Sendable (Receiver.Action, M) -> Bool,
        reply: @escaping @Sendable (M.StepReply, String?, Bool) throws -> TransitionEffectObservation?
    ) where Receiver.SystemModel == M {
        self.sender = sender
        self.port = copy == nil ? port : nil
        make = { Mailbox<Driver<M>.Request>(capacity: $0) }
        install = Driver<M>.install
        post = { physical, message in
            let sent = try LinkedDoorSend.action(message, as: Receiver.Action.self)
            let bound = try input(sent)
            guard try action(bound) == sent, var driver = physical as? Driver<M> else { throw SystemMachineError.memberMismatch }
            // The producer reserved this slot before writing, at input admission
            // or at the addressed send. A broken promise is a fault, never a veto.
            do {
                try driver.post(bound, ticket: message.lease?.address.ticket)
            } catch {
                throw SystemMachineError.exceededQueueBound
            }
            return driver
        }
        label = { queue, index, endpoint, leases in
            guard let inbox = queue as? Mailbox<Driver<M>.Request> else { throw SystemMachineError.memberMismatch }
            let request = inbox.pending[index]
            let sent = try action(request.input)
            var message = try TransitionEffectObservation.door(sent, named: role, call: Receiver._systemFormalCall(for: sent))
            if let ticket = request.ticket {
                let (call, address) = try leases.request(at: endpoint, ticket: ticket)
                message.address = address
                message.lease = call
            }
            return message
        }
        carried = LinkedDoorSend.effectName(role)
        dropped = []
        linkedMember = receiver
        self.capacity = capacity
        self.delivery = delivery
        deliver = { wire, models, physical, demand, services, visit in
            let states = models.members
            guard let driver = physical as? Driver<M>, let request = driver.inbox.pending.first
            else { throw SystemMachineError.memberMismatch }
            let selected = try action(request.input)
            let route = try request.ticket.map { try models.leases.request(at: wire.endpoint, ticket: $0) }
            func answer(_ value: M.StepReply, recording: Bool) throws -> (leases: LinkedLeases, label: TransitionEffectObservation?) {
                guard let (call, address) = route else { throw SystemMachineError.memberMismatch }
                // Validate the case against the reserved operation even when no
                // observer needs to see the payload or the caller's address.
                var result = try reply(value, address.operation, recording)
                result?.address = address
                result?.lease = call
                var leases = models.leases
                try leases.complete(call, at: address)
                return (leases, result)
            }
            if let copy {
                let state = states[receiver]
                guard let index = state.copies.firstIndex(where: { $0.number == copy.number }),
                      let machine = state.copies[index].machine as? Receiver else { throw SystemMachineError.memberMismatch }
                return try driver.visitDelivery(machine, box: receiver, demand: demand, services: services,
                    binding: (selected, admits), reply: answer, replacing: { state.replacing(index, with: $0, requests: $1) }, visit: visit)
            }
            let machine = try states[receiver].machine(as: Receiver.self)
            try driver.visitDelivery(machine, box: receiver, demand: demand, services: services,
                binding: (selected, admits), reply: answer, replacing: { SystemMemberStep(member: SystemMemberState($0), requests: $1) },
                visit: visit)
        }
    }

    /// The wire from every output of the member at `sender` to the model's `@Outputs` method: `handler` runs the
    /// method on the whole model with the output as the member's typed `Output`, inside the same authored turn.
    public init<M: Model>(
        from sender: Int, receiver: M.Type,
        reply: @escaping @Sendable (M.StepReply, String?, Bool) throws -> TransitionEffectObservation?,
        method: String, location: AuthoredBranchLocation?,
        handler: @escaping @Sendable (inout Spec.Model, M.Output) throws -> Void,
        dropping dropped: Set<String> = [], capacity: Int, delivery: Spec.Action,
        outputPort: Int
    ) {
        self.sender = sender
        handlerName = method
        self.outputPort = outputPort
        carried = nil
        self.dropped = dropped
        linkedMember = sender
        self.capacity = capacity
        self.delivery = delivery
        install = Driver<M>.install
        (make, post, label, deliver) = Self.publications(of: receiver, reply: reply) { models, output, demand, services, visit in
            try Spec.visitOwn(models, receiving: demand, services: services, {
                if _TakenOutputs.observer != nil {
                    _TakenOutputs.record(M._Outputs._observation(output), from: Spec.members[sender].role,
                                         handler: method, location: location)
                }
                try handler(&$0, output)
            }, visit)
        }
    }
}

/// One `Passthrough` line of a system: an action of a member that is an outside input of the system, or an effect of
/// a member that leaves the system. Neither waits in a queue.
public struct SystemPassthrough<Spec: SystemSpecification>: Sendable {
    struct Input: Sendable {
        let send: @Sendable ([SystemMemberState], Spec.Action, ServiceCalls?, SystemBoxVisitor) throws -> Void
        let candidates: @Sendable (SystemMemberState) throws -> [Spec.Action]
        let memberAction: @Sendable (Spec.Action) -> (any Hashable & Sendable)?
        /// The member's arguments of the system's action, for its formal call. Nil for another action.
        let arguments: @Sendable (SystemMemberState, Spec.Action) throws -> [TLAValue]?
        /// The same without a state, for a message sent to the system through a `@Linked` door. Nil for another action.
        let sentArguments: @Sendable (Spec.Action) throws -> [TLAValue]?
        /// The names of those arguments (`SystemMemberMachine._systemFormalLabels`).
        let sentLabels: @Sendable (Spec.Action) -> [String]?
        /// Whether a caller awaits the member's answer to the system's action; false for another action.
        let hasReply: @Sendable (Spec.Action) -> Bool
    }

    let member: Int
    /// The name of the system's action or effect.
    let name: String
    /// The member's effect, by its base name, or nil for an action.
    let effect: String?
    /// The outside input, or nil for an effect.
    let input: Input?

    /// Passes the action of the box at `member`, whose machine is `Machine`, without arguments through as the system's
    /// action `action(entry)`. `memberAction` takes the box's action out of the system's.
    public init<Machine: SystemMemberMachine>(
        member: Int, _: Machine.Type, _ entry: SystemAction<Machine.Action>, written _: String, name: String,
        action: @escaping @Sendable (Machine.Action) -> Spec.Action,
        memberAction: @escaping @Sendable (Spec.Action) -> Machine.Action?
    ) {
        self.member = member
        self.name = name
        effect = nil
        let own = entry.action, system = action(own)
        let selected: @Sendable (Spec.Action) -> Machine.Action? = { memberAction($0) == own ? own : nil }
        input = Input(send: { states, action, services, visit in
            guard selected(action) != nil else { throw SystemMachineError.memberMismatch }
            try states[member].machine(as: Machine.self).visitInputBox(own, box: member, services: services, replacing: {
                SystemMemberStep(member: SystemMemberState($0), requests: $1)
            }, visit)
        }, candidates: { _ in [system] }, memberAction: selected, arguments: Self.arguments(Machine.self, selected),
            sentArguments: { action in try selected(action).map { try Machine._systemFormalCall(for: $0).arguments } },
            sentLabels: { action in selected(action).map(Machine._systemFormalLabels) },
            hasReply: { action in selected(action).map(Machine._hasReply) ?? false })
    }

    /// Passes the action with arguments of the member at `member` through as the system's actions `action(_:)`: one
    /// for each of the member's own candidates of the kind, so the system explores the member's argument domain.
    public init<Machine: SystemMemberMachine, Call: SystemActionCall>(
        member: Int, _: Machine.Type, _ entry: Call, written _: String, name: String,
        action: @escaping @Sendable (Machine.Action) -> Spec.Action,
        memberAction: @escaping @Sendable (Spec.Action) -> Machine.Action?
    ) where Call.Result == Machine.Action {
        self.member = member
        self.name = name
        effect = nil
        let matches = entry._lift.matches
        @Sendable func candidates(_ machine: Machine) throws -> [Machine.Action] {
            try machine.actionCandidates().filter(matches)
        }
        let selected: @Sendable (Spec.Action) -> Machine.Action? = { memberAction($0).flatMap { matches($0) ? $0 : nil } }
        input = Input(send: { states, sent, services, visit in
            guard let own = selected(sent) else { throw SystemMachineError.memberMismatch }
            try states[member].machine(as: Machine.self).visitInputBox(own, box: member, services: services, replacing: {
                SystemMemberStep(member: SystemMemberState($0), requests: $1)
            }, visit)
        }, candidates: { state in
            try candidates(state.machine(as: Machine.self)).map(action)
        }, memberAction: selected, arguments: Self.arguments(Machine.self, selected),
            sentArguments: { action in try selected(action).map { try Machine._systemFormalCall(for: $0).arguments } },
            sentLabels: { action in selected(action).map(Machine._systemFormalLabels) },
            hasReply: { action in selected(action).map(Machine._hasReply) ?? false })
    }

    /// Passes the effect written `written` of the box at `member` through as the system's effect `name`.
    public init<Machine: SystemMemberMachine>(
        member: Int, _: Machine.Type, _: SystemNoAction, written: String, name: String,
        action _: @escaping @Sendable (Machine.Action) -> Spec.Action,
        memberAction _: @escaping @Sendable (Spec.Action) -> Machine.Action?
    ) {
        self.member = member
        self.name = name
        effect = written
        input = nil
    }

    /// The member's arguments of a system's action that passes one of its actions through.
    private static func arguments<Machine: SystemMemberMachine>(
        _: Machine.Type, _ memberAction: @escaping @Sendable (Spec.Action) -> Machine.Action?
    ) -> @Sendable (SystemMemberState, Spec.Action) throws -> [TLAValue]? {
        { state, action in
            guard let own = memberAction(action) else { return nil }
            return try state.machine(as: Machine.self).formalCall(for: own).arguments
        }
    }
}

/// A claim over the full system, including its members and queued deliveries.
public struct SystemClaim<Spec: SystemSpecification>: Sendable {
    enum Kind: Sendable {
        case invariant(swiftName: String, @Sendable (Spec.Model) throws -> Bool)
        case move(swiftName: String, @Sendable (SystemSnapshot, SystemSnapshot) throws -> Bool)
        case reachable(@Sendable (Spec.Model) throws -> Bool)
        case temporal(TemporalCondition<_TemporalScope>, (@Sendable (Spec.Model) -> [any Sendable])?,
                      @Sendable (Spec.Model) throws -> TemporalProperty)
        /// A keyed domain needs configured ids, but its operator is known before invoking the Bool getter.
        case temporalPerId(TemporalCondition<_TemporalScope>, @Sendable (Spec.Model) throws
            -> [(id: String, formula: @Sendable (Spec.Model) throws -> TemporalProperty)])
        case refinement(swiftName: String, @Sendable (SystemMachine<Spec>, any _RefinementVisitor<SystemMachine<Spec>>) throws -> Void)
    }

    let property: Spec.Property
    let name: String
    let kind: Kind
    private(set) var observesSystem: _SystemObservation = .idle

    public static func invariant(_ property: Spec.Property, name: String, swiftName: String? = nil,
                                 observesSystem: _SystemObservation = .idle, _ holds: @escaping @Sendable (Spec.Model) throws -> Bool) -> Self {
        Self(property: property, name: name, kind: .invariant(swiftName: swiftName ?? name, holds), observesSystem: observesSystem)
    }

    /// The getter reads the destination with the complete source bound as `previous`. A field read
    /// does not probe any other enabled turn at either end of the move.
    public static func move(_ property: Spec.Property, name: String, swiftName: String, observesSystem: _SystemObservation,
                            _ holds: @escaping @Sendable (Spec.Model) throws -> Bool) -> Self where Spec.Model: Sendable {
        Self(property: property, name: name, kind: .move(swiftName: swiftName) { before, after in
            try _authoredMove(from: before, to: after, load: { snapshot in
                try SystemMachine<Spec>.model(at: snapshot, observing: observesSystem)
            }, holds)
        }, observesSystem: observesSystem)
    }

    public static func reachable(_ property: Spec.Property, name: String, observesSystem: _SystemObservation = .idle,
                                 _ holds: @escaping @Sendable (Spec.Model) throws -> Bool) -> Self {
        Self(property: property, name: name, kind: .reachable(holds), observesSystem: observesSystem)
    }

    /// The checked shape binds the getter without asking it for an initial truth value.
    public static func temporal(_ property: Spec.Property, name: String, observesSystem: _SystemObservation = .idle,
                                shape: TemporalCondition<_TemporalScope>,
                                selections: (@Sendable (Spec.Model) -> [any Sendable])? = nil,
                                _ formula: @escaping @Sendable (Spec.Model) throws -> TemporalProperty) -> Self {
        Self(property: property, name: name, kind: .temporal(shape, selections, formula), observesSystem: observesSystem)
    }

    /// A claim made once for each id: `eachId` is its temporal word, and `holds` gives each id its Bool.
    public static func temporal<Key: Hashable & Sendable>(
        _ property: Spec.Property, name: String, observesSystem: _SystemObservation = .idle,
        eachId word: @escaping @Sendable (Bool) -> TemporalProperty,
        _ holds: @escaping @Sendable (Spec.Model) throws -> TotalMap<Key, Bool>
    ) -> Self {
        Self(property: property, name: name, kind: .temporalPerId(word(false).map { _ in .state }, { model in
            let keys = try holds(model).keys
            return _claimIds(keys).map { key in
                (id: _reportValue(key), formula: { model in
                    let current = try holds(model)
                    precondition(current.count == keys.count, "The ids of '\(name)' must be the same in every state.")
                    return word(current[key])
                })
            }
        }), observesSystem: observesSystem)
    }
}
