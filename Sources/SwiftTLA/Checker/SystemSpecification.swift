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
    name: String, observesSystem: _SystemObservation, holds: @Sendable (Model, _AuthoredCursor.Query) throws -> Bool
)

/// A check on both endpoints of a complete step, after synchronous handlers finish.
@_documentation(visibility: internal)
public typealias SystemActionConstraint<Model> = (
    name: String, observesSystem: _SystemObservation, allows: @Sendable (Model, Model, _AuthoredCursor.Query) throws -> Bool
)

/// What `@TLAModel` writes for a system: its members, its wires and its claims, in the order written.
public protocol SystemSpecification: Sendable {
    /// The author's system struct.
    associatedtype Model: _HeldFields
    associatedtype SystemEffects
    /// The actions of the model's own part, which a `Wire` with an own end names: none for a model without one.
    associatedtype OwnAction: Hashable & Sendable = Never
    /// The bound owner's own calls and fields. Roles retain their own names.
    static func _inputCall(_ action: Action) throws -> (FormalActionCall, [String])?
    static func _boundCall(_ action: Action) -> FormalActionCall?
    static var _ownerRecord: (@Sendable (Model) throws -> TLAValue)? { get }
    /// The model's own Configuration: its `let` fields without a value. Its members' Configurations are built from it.
    associatedtype Configuration: GeneratedModelConfiguration = EmptyModelConfiguration
    /// What the app passes to start the system: `any Model.Services`, the services its own part and its members ask.
    associatedtype Gateway: Sendable = NoServices
    /// The system's actions: its inputs, the deliveries of its wires, and the
    /// inside steps of each member, under the member's role.
    associatedtype Action: Hashable & Sendable
    associatedtype Property: Hashable & CaseIterable & Sendable
    /// The holder's typed output as an application receives it.
    associatedtype Output: Sendable
    static var name: String { get }
    /// The output of a request that left the system: `request`'s public name and values as a case of `Output`.
    static func output(_ request: TransitionEffectObservation) throws -> Output
    /// Operations and fields on the enclosing value have no member slot.
    static func _networkRoots(_ parts: SystemModels) throws -> [Model]
    static func _recordedRoot(_ parts: SystemModels, selecting saved: TLAStateProjection) throws -> Model?
    static func _recordedOwnerAction(_ call: FormalActionCall, pools: MemberIDPools) throws -> Action?
    static func _receive(_ response: any Sendable, address: LinkedReturnAddress, on model: inout Model) throws
    /// Enumerate outside inputs in declaration and domain order. An owner with none emits an empty visitor.
    static func _visitOwnerInputs(_ model: Model, pools: MemberIDPools, _ visit: (Action) throws -> Void) throws
    /// Classify the typed action without evaluating its domain or rendering arguments.
    static func _isInput(_ action: Action) -> Bool
    /// Check just an explicit external binding. Internal calls bypass external argument domains.
    static func _acceptsArguments(_ action: Action, on model: Model, refusals: RefusalReasons?) throws -> Bool
    static func _ownerFinished(_ model: Model) -> Bool
    static var _ownerInputs: [String: String] { get }
    static var _ownerTurnCount: Int { get }
    static var _ownerChecksDeadlock: Bool { get }
    static func _ownAction(_ action: Action) -> OwnAction?
    static func _ownerCall(_ action: OwnAction) throws -> FormalActionCall
    static func _ownerLabels(_ action: OwnAction) -> [String]
    static func _ownerReplies(_ action: OwnAction) -> Bool
    static func _ownerLocation(_ name: String) -> AuthoredBranchLocation?
    static func _ownerFairness(_ configuration: Configuration) throws -> [MachineFairnessCondition<SystemSnapshot<Self>, Action>]
    static func _ownerFields(_ model: Model) -> [(name: String, value: String)]
    static var _ownerFieldNames: [String] { get }
    static func _ownerProjection(_ model: Model, exported: Bool) throws -> TLAStateProjection
    static var _ownerPosition: (field: String, constant: String?)? { get }
    static var _ownerLocals: [String: Bool] { get }
    static var members: [SystemMember<Self>] { get }
    static var authoredInvariantLocations: [Property: AuthoredBranchLocation] { get }
    /// Source information used only when explaining a counterexample.
    static var _bindings: [SystemLinkReference] { get }
    static var _requirements: [String] { get }
    /// Nil for fixed sites. An empty family still has a site but no binding.
    static func _ownerBindings(_ model: Model) -> [_BoundTurn<OwnAction>]?
    static func _ownerAction(_ turn: _OwnedTurn) -> Action?
    static func _takeOwnerTurn(_ turn: _OwnedTurn, on model: inout Model, services: ServiceCalls?, choices: ChoiceScript?, assertions: _AuthoredAssertions?) throws -> Bool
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
    static var claims: [SystemClaim<Self>] { get }
    static var _assumptions: [SystemAssumption<Model>] { get }
    static var _stateConstraints: [SystemStateConstraint<Model>] { get }
    static var _actionConstraints: [SystemActionConstraint<Model>] { get }
    /// The built-in check that no queue holds more than its capacity, when the system has a wire.
    static var queueOverfill: Property? { get }
    /// The built-in check that every receiver takes the message at the front of its queue, when the system has a wire.
    static var unacceptedMessage: Property? { get }
    /// The built-in check that no message waits where no step at all can run, when the system has a wire.
    static var stuckMailbox: Property? { get }
    /// The author's struct with its own part and each member at its state.
    static func load(_ members: SystemModels) throws -> Model
    /// Whether this declaration or any of its children needs network startup, even when a family is empty.
    static var _hasLinkedMembers: Bool { get }
    /// Linked roots keep their installed endpoints when crossing the live value boundary.
    static var _transport: WritableKeyPath<Model, _InstalledTransport?>? { get }
    /// The complete owned start set. An empty set means that no start is possible.
    static func _ownedInitialValues(configuration: Configuration, checking: inout _FixedConfiguration?) throws -> [Model]
    /// The fixed settings of a target constructed by a refinement.
    static func _refinementConfiguration(of model: Model) -> Configuration
    /// A dictionary client may use the links supplied by its holder.
    static func bindCaller<Caller>(_ model: inout Model, id: MemberID<Caller>)
    /// Runs the owner's input on its stored value. Deliveries and process turns cannot enter here.
    static func perform(_ action: Action, on model: inout Model, choices: ChoiceScript?, assertions: _AuthoredAssertions?) throws -> TransitionEffectObservation?
    /// Each member's machine in declaration order.
    static func store(_ model: Model, into members: SystemModels) throws -> [SystemMemberState]
    /// What the model's own part said in a step, taken from the model.
    static func _said(_ model: inout Model) -> [TransitionEffectObservation]
}

extension SystemSpecification where Model: _LinkedComposable, Model._Turn == _OwnedTurn, Model._Action == Action {
    public static func _ownerAction(_ turn: _OwnedTurn) -> Action? { Model._ownedAction(turn) }
    public static func _takeOwnerTurn(_ turn: _OwnedTurn, on model: inout Model, services: ServiceCalls?, choices: ChoiceScript?, assertions: _AuthoredAssertions?) throws -> Bool {
        try model._take(turn, includeStutters: true, services: services, choices: choices, assertions: assertions)
    }
}

extension SystemSpecification {
    public static var authoredInvariantLocations: [Property: AuthoredBranchLocation] { [:] }
    public static func _networkRoots(_: SystemModels) throws -> [Model] {
        throw ModelCompositionError.missingBinding(Model.self, "linked roots")
    }
    public static func _recordedRoot(_: SystemModels, selecting _: TLAStateProjection) throws -> Model? { nil }
    public static func _recordedOwnerAction(_: FormalActionCall, pools _: MemberIDPools) throws -> Action? { nil }
    public static func _receive(_: any Sendable, address _: LinkedReturnAddress, on _: inout Model) throws {
        throw ModelCompositionError.missingBinding(Model.self, "reply handler")
    }
    public static func _ownerFinished(_: Model) -> Bool { true }
    public static var _ownerInputs: [String: String] { [:] }
    public static var _ownerTurnCount: Int { 0 }
    public static var _ownerChecksDeadlock: Bool { true }
    public static func _ownAction(_ action: Action) -> OwnAction? { nil }
    public static func _ownerCall(_ action: OwnAction) throws -> FormalActionCall {
        throw ModelCompositionError.missingBinding(Model.self, "formal owner call")
    }
    public static func _ownerLabels(_ action: OwnAction) -> [String] { [] }
    public static func _ownerReplies(_ action: OwnAction) -> Bool { false }
    public static func _ownerLocation(_ name: String) -> AuthoredBranchLocation? { nil }
    public static func _ownerFairness(_ configuration: Configuration) throws -> [MachineFairnessCondition<SystemSnapshot<Self>, Action>] { [] }
    public static func _ownerFields(_ model: Model) -> [(name: String, value: String)] { [] }
    public static func _ownerProjection(_ model: Model, exported: Bool) throws -> TLAStateProjection { try _nativeFormalProjection([]) }
    public static var _ownerPosition: (field: String, constant: String?)? { nil }
    public static var _ownerLocals: [String: Bool] { [:] }
    public static func bindCaller<Caller>(_ model: inout Model, id: MemberID<Caller>) {}
    public static func _inputCall(_: Action) throws -> (FormalActionCall, [String])? { nil }
    public static func _boundCall(_: Action) -> FormalActionCall? { nil }
    public static var _ownerRecord: (@Sendable (Model) throws -> TLAValue)? { nil }
    public static var _hasLinkedMembers: Bool { false }
    public static func _ownedInitialValues(configuration _: Configuration, checking _: inout _FixedConfiguration?) throws -> [Model] {
        throw ModelCompositionError.missingBinding(Model.self, "owned initial values")
    }
    /// An own part without an `@Outputs` enum says nothing.
    public static func _said(_ model: inout Model) -> [TransitionEffectObservation] { [] }
    public static func _ownerBindings(_: Model) -> [_BoundTurn<OwnAction>]? { nil }

    public static func _ownerAction(_: _OwnedTurn) -> Action? { nil }
    public static func _takeOwnerTurn(_: _OwnedTurn, on _: inout Model, services _: ServiceCalls?, choices _: ChoiceScript?, assertions _: _AuthoredAssertions?) throws -> Bool {
        throw ModelCompositionError.missingBinding(Model.self, "owner turn")
    }

    /// The network schedules only the owner's prefix. Members have their own physical sites.
    static func visitOwnerTurns(_ model: Model, at site: Int? = nil, for selected: Action? = nil, picking picker: ChoicePicker? = nil,
                                _ visit: (_OwnedTurn, Action) throws -> Void) throws {
        func offer(_ turn: _OwnedTurn) throws {
            guard let action = _ownerAction(turn) else { throw ModelCompositionError.unknownTurn(role: name, site: turn.number) }
            if selected == nil || selected == action { try visit(turn, action) }
        }
        if let bindings = _ownerBindings(model) {
            try visitBindingsAtSite(bindings, picking: site != nil && selected == nil ? picker : nil, matching: {
                site == nil || $0.site == site
            }) {
                try offer($0.owned(number: 1, box: 0))
                return true
            }
        } else {
            for index in 0..<_ownerTurnCount where site == nil || index + 1 == site {
                try offer(_OwnedTurn(number: index + 1, box: 0, turn: index + 1))
            }
        }
    }

    public static var _bindings: [SystemLinkReference] { [] }
    public static var _requirements: [String] { [] }
    public static var _links: [SystemLink] { [] }
    public static var _valueSymmetry: ValueSymmetryRecord? { nil }

    /// Every claim of every member, under its role. A member without claims adds none.
    public static var memberProperties: [Property] { members.flatMap { $0.claims.properties.compactMap { $0 } } }

    /// Post requests to their bound drivers, retaining the owner's own outputs in order.
    static func route(_ requests: [SystemBoxRequest], into states: inout [SystemMemberState],
                      routes: SystemRoutes<Self>, leases: inout LinkedLeases, includePosts: Bool) throws
        -> (outputs: [TransitionEffectObservation], posts: [_WirePost]) {
        guard !requests.isEmpty else { return ([], []) }
        let members = Self.members
        var posts: [_WirePost] = []
        var outputs: [TransitionEffectObservation] = []
        let wires = routes.wires
        func post(_ message: TransitionEffectObservation, from box: Int, through binding: SystemLinkReference?) throws {
            var request = message
            var sender = box
            let door = LinkedDoorSend.isDoorMessage(request)
            if door {
                if request.arguments.isEmpty, request.retirement == nil {
                    try retireCopy(request, routes: routes, states: &states, leases: &leases, outputs: &outputs)
                    return
                }
                if let binding {
                    request = request.forwarded(to: binding.destination, from: box)
                    let hop = LinkedReturnAddress.Hop(role: members[box].role,
                                                      requirement: binding.requirement, copy: request.copyNumber)
                    request.address?.hops.insert(hop, at: 0)
                    request.retirement?.insert(hop, at: 0)
                    request.copyNumber = nil
                    sender = members.count
                }
                if case .requirement = request.destination {
                    guard sender == members.count else { throw ModelCompositionError.unresolvedLink(members[box].role) }
                    outputs.append(request)
                    return
                }
            }
            if box == members.count && !door {
                outputs.append(request)
                return
            }
            if let path = request.retirement {
                leases.retire(path)
                return
            }
            if let index = routes.destination(of: request, sender: sender, owner: members.count) {
                let wire = wires[index]
                let other = wire.counterpart
                if let address = request.address {
                    if wire.carried != nil {
                        guard request.lease == nil,
                              request.callerSlots.count == address.hops.count,
                              let other else {
                            throw ModelCompositionError.invalidWire(role: members[wire.linkedMember].role, copy: wire.copyNumber,
                                                                     problem: .unboundReply)
                        }
                        let (slots, overflow) = wire.capacity.addingReportingOverflow(wires[other].capacity)
                        guard !overflow else { throw ModelCompositionError.exceededQueueBound }
                        request.lease = try leases.reserve(address, on: wire.endpoint, through: request.callerSlots, capacity: slots)
                    } else {
                        throw ModelCompositionError.invalidWire(role: members[wire.linkedMember].role, copy: wire.copyNumber, problem: .replyOnOutbox)
                    }
                }
                request.copyNumber = nil
                try states[wire.linkedMember].updateDriver(for: wire.copyNumber, role: members[wire.linkedMember].role) { _, driver in
                    guard let driver else {
                        throw ModelCompositionError.invalidWire(role: members[wire.linkedMember].role, copy: wire.copyNumber, problem: .missingDriver)
                    }
                    guard let next = try wire.post(driver, request) else { return driver }
                    if includePosts { posts.append(wire.publication(request, in: members)) }
                    return next
                }
            } else if door || request.address != nil {
                guard sender == members.count, let id = request.copyNumber,
                      case .member(let box, _) = request.destination, members.indices.contains(box),
                      members[box].isLinked else {
                    throw ModelCompositionError.unresolvedLink(request.destination?.name ?? request.baseName)
                }
                // The addressed door existed when it accepted this send. Only
                // revocation can explain its absence from the committed roster.
                let present = states[box].copies.contains { $0.number == id }
                guard LeasePool.receiverReview(copy: members[box].isCopies, present: present, reset: false,
                                               directed: request.address != nil || request.lease != nil) == .revoke else {
                    throw ModelCompositionError.invalidWire(role: members[box].role, copy: id, problem: .unroutableSend)
                }
            }
        }
        // A single commit may alternate direct and forwarded sends to the
        // same inbox. Resolve each occurrence in the order the caller made it.
        for made in requests {
            guard let box = made.owner.first else {
                guard made.callerCopy == nil else { throw ModelCompositionError.requestInsideWiredMember }
                try post(made.request, from: made.box, through: routes.binding(from: made.box, to: made.request.destination))
                continue
            }
            guard members.indices.contains(box), states.indices.contains(box),
                  !members[box].isLinked, LinkedDoorSend.isDoorMessage(made.request) else {
                throw ModelCompositionError.requestInsideWiredMember
            }
            let copy = members[box].isCopies ? made.callerCopy : nil
            let place = copy.flatMap { id in states[box].copies.firstIndex { $0.number == id } }
            guard !members[box].isCopies || place != nil else { throw ModelCompositionError.requestInsideWiredMember }
            // A supplied door has no child transport. Bind it at its owner
            // without re-entering the child or replaying any handler.
            if made.owner.count == 1, let binding = routes.binding(from: box, to: made.request.destination) {
                var message = made.request
                message.copyNumber = copy
                try post(message, from: box, through: binding)
                continue
            }
            let nested = _AuthoredRequest(owner: made.owner.dropFirst(), callerCopy: copy == nil ? made.callerCopy : nil,
                                          output: made.request)
            let result = try states[box].post(nested, at: place, role: members[box].role, includePosts: includePosts)
            posts += result.posts
            for var message in result.outputs {
                if let copy { message.copyNumber = copy }
                try post(message, from: box, through: routes.binding(from: box, to: message.destination))
            }
        }
        return (outputs, posts)
    }

    /// Rebind child storage on the holder that committed, including changes to child copies.
    static func updatedOwner(_ owner: NetworkOwner?, _ members: [SystemMemberState],
                             _ configuration: SystemConfiguration, queues: [any WireMailbox]) throws -> NetworkOwner {
        var models = SystemModels(members: members, configuration: configuration, owner: owner)
        let wires = SystemSnapshot<Self>.wires(for: members)
        guard queues.count == wires.count else {
            throw ModelCompositionError.wireCount(expected: wires.count, actual: queues.count)
        }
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
    static func visitOwn(_ models: SystemModels, continuing sender: ChoiceScript? = nil, receiving: ReceiverDemand? = nil,
                         resuming cursor: _AuthoredCursor? = nil, services: ServiceCalls?,
                         _ body: (inout Model, ChoiceScript, _AuthoredAssertions?) throws -> Void, _ visit: SystemBoxVisitor) throws {
        // A synchronous handler sees the preceding handler's installed members.
        // All other operations already start from the bound root.
        let root = try sender != nil ? load(models) : models._root(as: Model.self)
        let bind = try services?.binding(for: Model.self)
        try _forEachAuthoredSuccessor(of: root, events: visit, continuing: sender,
                                      receiving: receiving, resuming: cursor, { model, choices, assertions in
            try visit(.attempt)
            try bind?(&model, services)
            try body(&model, choices, assertions)
            try bind?(&model, nil)
        }, said: _said, requests: { next, made, choices, taken in
            try receiving?.accepted()
            let stored = try store(next, into: models)
            let changes = stored.enumerated().map { SystemBoxState(box: $0.offset, member: $0.element) }
            var step = SystemBoxStep(members: changes, requests: made.map { SystemBoxRequest(box: stored.count, made: $0) })
            step.choices = choices
            step.owner = NetworkOwner(next)
            try visit(.step(step, taken: taken ?? []))
        })
    }

    /// One member turn can carry both sends to supplied doors and a batch of
    /// synchronous outputs. Continue the sender's script through the same
    /// modifying accessor that consumes the batch in an ordinary owned call.
    static func settle(_ step: SystemBoxStep, from models: SystemModels, services: ServiceCalls?, resuming cursor: _AuthoredCursor?,
                       handlers: [Int: SystemHandler<Self>], _ visit: SystemBoxVisitor) throws {
        guard let sender = step.requests.first?.box, let handler = handlers[sender] else {
            return try visit(.step(step))
        }
        var pending = step
        var batch: [TransitionEffectObservation] = []
        try pending.requests.removeAll { made in
            guard made.box == sender else { throw ModelCompositionError.invalidSender(expected: sender, actual: made.box) }
            if LinkedDoorSend.isDoorMessage(made.request) { return false }
            if !handler.dropped.contains(made.request.baseName) { batch.append(made.request) }
            return true
        }
        guard !batch.isEmpty else { return try visit(.step(pending)) }
        var current = models.members
        for box in step.members { current[box.box] = box.member }
        let parts = SystemModels(members: current, configuration: models.configuration,
                                 owner: step.owner ?? models.owner, leases: models.leases)
        try handler.run(parts, batch, services, step.choices ?? ChoiceScript(), cursor?.handler) { event in
            guard case .step(var next, _, let consumed, _) = event else {
                if case .capacityRejected = event { try visit(event) }
                return
            }
            // Sends made by the child precede those made by the holder.
            next.requests = pending.requests + next.requests
            try visit(.step(next, taken: consumed))
        }
    }
}

public enum ModelCompositionError: Error, Equatable, Sendable {
    /// A step lacks a finite reservation or published more messages than it allows.
    case exceededQueueBound
    /// Member indices are zero-based declaration slots. A copy ID is the authored dictionary key.
    case missingMember(index: Int, available: Int)
    case missingCopy(role: String, id: String)
    case expectedSingle(role: String)
    case expectedCopies(role: String)
    case missingOwner(expected: String)
    case missingBinding(owner: String, operation: String)
    case unsupportedInput(owner: String, action: String)
    case wrongReply(expected: String, actual: String?)
    case wrongType(site: String, expected: String, actual: String)
    case unknownTurn(role: String, site: Int)
    case invalidProjection(model: String, field: String)
    case invalidPosition(field: String, expected: String)
    case invalidRefinementRole(target: String, source: String?)
    case invalidInboxPath([Int])
    case invalidCopyID(member: Int, expected: String, value: TLAValue?)
    case unknownWire(member: Int, output: Bool)
    case wireCount(expected: Int, actual: Int)
    case invalidWire(role: String, copy: Int?, problem: WireProblem)
    case invalidSender(expected: Int, actual: Int?)
    case copyMismatch(role: String, expected: Int?, actual: Int?)
    case mixedCopyBatch(member: Int, copies: [Int?])
    case invalidPublicationPort(member: Int, port: Int?, available: Int)
    case emptyMailbox(member: Int, output: Bool)
    case undrainedOutputs(receiver: String)
    case unexpectedReply(member: Int)
    case invalidCaller(LinkedReturnAddress)
    case invalidLeaseCapacity(endpoint: Int, capacity: Int)
    case callerAlreadyWaiting(LinkedReturnAddress)
    case invalidReturnPath(LinkedReturnAddress)
    case duplicateEndpoint(Int)
    case invalidLease(endpoint: Int, ticket: Int, problem: LeaseProblem)
    case consumedOccurrence(slot: Int)
    case invalidEvidence(owner: String, site: Int?, problem: EvidenceProblem)

    public enum WireProblem: Equatable, Sendable {
        case unboundReply, replyOnOutbox, missingDriver, missingHandler, unroutableSend
        case invalidRetirement, missingInbox, invalidEndpoint
    }

    public enum LeaseProblem: Equatable, Sendable {
        case unreserved, notPending, wrongEndpoint, wrongRoute, wrongCaller, noRequest, noMatchingCompletion
    }

    public enum EvidenceProblem: Equatable, Sendable {
        case missingAction, missingReply, incompleteDelivery, invalidDeliverySite, incompatibleTurn, missingCopy
        case invalidPrefix(slot: Int)
    }

    @_documentation(visibility: internal)
    public static func unsupportedInput(_ owner: Any.Type, _ action: Any) -> Self {
        .unsupportedInput(owner: String(reflecting: owner), action: String(describing: action))
    }

    @_documentation(visibility: internal)
    public static func missingBinding(_ owner: Any.Type, _ operation: String) -> Self {
        .missingBinding(owner: String(reflecting: owner), operation: operation)
    }

    static func typeMismatch(_ site: String, _ expected: Any.Type, _ actual: Any.Type) -> Self {
        .wrongType(site: site, expected: String(reflecting: expected), actual: String(reflecting: actual))
    }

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
