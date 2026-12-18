// The plumbing that lets one `SystemMachine` hold members of different types: each member's generated machine behind
// an existential, the wires between them, its passthroughs, the system's claims, and what `@TLAModel` writes for a
// system. Nothing here decides a step of the system; `SystemMachine.swift` takes the steps as the engine model
// `SystemScheduling` decides.
//
// See Documentation/Proposals/CheckingMachinesTogether.md.

/// A model that a system can hold as a member: a model of independent `@Action` steps, or a wired model. `@TLAModel`
/// gives the conformance to every such model. A wiring line names a member's actions and effects through it.
public protocol SystemMemberModel {
    associatedtype Machine: SystemMemberMachine where Machine.SystemModel == Self
}

/// The machine of a member of a system. A member has inputs (its actions, which the system passes through or wires
/// to), effects (its requests, which the system wires, passes through or ignores) and inside steps: the steps it takes
/// with no outside input. A model of `@Action` steps has no inside step; `@TLAModel` gives it the conformance and the
/// defaults below give it the rest. A wired model (`SystemMachine`) has its deliveries and its members' inside steps.
/// A member's `@Process` turns will be inside steps too.
public protocol SystemMemberMachine: StateMachine {
    /// The author's model struct.
    associatedtype SystemModel
    /// The model's effect family, as `@Effects` writes it, `NoWiredEffects`, or a wired model's passed-through
    /// effects. A wire names its effects here.
    associatedtype SystemEffects: WiredEffects
    /// The model's actions, as a model holding it names them: an instance member for each action (`SystemAction`, or a
    /// `SystemActionCall` for an action with arguments) and a static member of its own type for each action with
    /// arguments, which a `Passthrough` line names.
    associatedtype SystemActions
    static func initialMachines() throws -> [Self]
    /// The number of the member's inside steps, numbered from 1.
    @_documentation(visibility: internal)
    static var _systemInsideStepCount: Int { get }
    /// The machine after a step without the requests the step made, and those requests, in order.
    @_documentation(visibility: internal)
    func _systemStep() throws -> (member: Self, requests: [TransitionEffectObservation])
    /// The member's steps for its input `action`: each the member after it and the requests it made, in order.
    @_documentation(visibility: internal)
    func _systemSteps(for action: Action) throws -> [(member: Self, requests: [TransitionEffectObservation])]
    /// The member's steps for its inside step `number`: each with its action, the member after it and its requests.
    @_documentation(visibility: internal)
    func _systemInsideSteps(_ number: Int) throws
        -> [(action: Action, member: Self, requests: [TransitionEffectObservation])]
    /// The author's struct at this state, for the claims of a system.
    @_documentation(visibility: internal)
    func _systemModel() throws -> SystemModel
    /// The member's state for a report, each part under its path from the top model: `home.phone: ...`.
    @_documentation(visibility: internal)
    func _systemDescription(at path: String) throws -> [String]
}

/// A model of `@Action` steps: no inside step, each step through its own generated step, one part in a report.
extension SystemMemberMachine {
    public static var _systemInsideStepCount: Int { 0 }

    public func _systemSteps(for action: Action) throws -> [(member: Self, requests: [TransitionEffectObservation])] {
        var context = CheckingContext(registers: try initialCheckingRegisters())
        var steps: [(member: Self, requests: [TransitionEffectObservation])] = []
        _ = try visitSuccessors(for: action, checking: &context) { next in
            steps.append(try next._systemStep())
            return true
        }
        return steps
    }

    public func _systemInsideSteps(_: Int) throws
        -> [(action: Action, member: Self, requests: [TransitionEffectObservation])] { [] }

    public func _systemDescription(at path: String) throws -> [String] {
        [path + ": " + (try describeForReport(snapshot))]
    }
}

/// What `@TLAModel` writes for a system: its members, its wires, its passthroughs and its claims, in the order written.
public protocol SystemSpecification: Sendable {
    /// The author's system struct.
    associatedtype Model
    /// The system's effects: one for each passed-through effect. A model holding the system wires them.
    associatedtype SystemEffects: WiredEffects
    /// The system's passed-through actions, as a model holding the system names them.
    associatedtype SystemActions
    /// The actions of the model's own part, which a `Wire` with an own end names: none for a model without one.
    associatedtype OwnAction: Hashable & Sendable = Never
    /// The effects of the model's own part, which a `Wire` from the model's own effect names.
    associatedtype OwnEffect = Never
    /// The system's actions: one for each passed-through action, the deliveries and discards of its wires, and the
    /// inside steps of each member, under the member's role.
    associatedtype Action: Hashable & Sendable
    associatedtype Property: Hashable & CaseIterable & Sendable
    static var name: String { get }
    static var members: [SystemMember<Self>] { get }
    static var wires: [SystemWire<Self>] { get }
    /// The `Passthrough` lines, in the order written. `Ignored` lines need no table: an effect no line carries is dropped.
    static var passthroughs: [SystemPassthrough<Self>] { get }
    static var claims: [SystemClaim<Self>] { get }
    /// The built-in check that no queue holds more than its capacity, when the system has a wire.
    static var queueOverfill: Property? { get }
    /// The built-in check that a `.fail` wire's receiver takes its message, when the system has such a wire.
    static var unacceptedMessage: Property? { get }
    /// The author's struct with its own part and each member at its state.
    static func load(_ members: SystemModels) throws -> Model
}

extension SystemSpecification {
    /// Every claim of every member, under its role. A member without claims adds none.
    public static var memberProperties: [Property] { members.flatMap(\.properties) }

    /// The outside inputs of the system at `states`: each step of each passed-through action, at each of the
    /// member's arguments, with the box it steps.
    static func inputs(at states: [SystemMemberState]) throws
        -> [(action: Action, box: Int, step: SystemMemberStep)] {
        var result: [(action: Action, box: Int, step: SystemMemberStep)] = []
        for passthrough in passthroughs {
            guard let input = passthrough.input else { continue }
            for (action, step) in try input.steps(states[passthrough.member]) {
                result.append((action: action, box: passthrough.member, step: step))
            }
        }
        return result
    }

    /// `queues` with each of `requests`, made by a step of the member at `box`, at the end of its wire's queue, and
    /// the passed-through requests, under their public names, as the step's outputs. A request no line carries is an
    /// ignored effect, and is dropped: Swift checks that the wiring names every effect of every member, also the
    /// passed-through effects of a wired member (`_EveryEffect`).
    static func route(_ requests: [TransitionEffectObservation], from box: Int,
                      onto queues: [[TransitionEffectObservation]])
        -> (queues: [[TransitionEffectObservation]], outputs: [TransitionEffectObservation]) {
        var queues = queues, outputs: [TransitionEffectObservation] = []
        for request in requests {
            let effect = String(request.baseName)
            if let wire = wires.firstIndex(where: { $0.sender == box && $0.effect == effect }) {
                queues[wire].append(request)
            } else if let passthrough = passthroughs.first(where: { $0.member == box && $0.effect == effect }) {
                outputs.append(TransitionEffectObservation(
                    signature: passthrough.name + request.signature.dropFirst(request.baseName.count),
                    arguments: request.arguments))
            }
        }
        return (queues, outputs)
    }
}

public enum SystemMachineError: Error, Equatable, Sendable {
    /// A member's state is not of the member's model. A system always stores each member's own machine.
    case memberMismatch
    /// The temporal claim's formula has another shape at another state: only its conditions may depend on the state.
    case temporalShapeChanged(String)
}

/// One member's machine at one state of a system.
public struct SystemMemberState: Hashable, Sendable {
    let base: any SystemMemberMachine

    init(_ base: any SystemMemberMachine) {
        self.base = base
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        sameMemberSnapshot(lhs.base, rhs.base)
    }

    public func hash(into hasher: inout Hasher) {
        hashMemberSnapshot(base, into: &hasher)
    }

    func machine<Machine: SystemMemberMachine>(as _: Machine.Type) throws -> Machine {
        guard let machine = base as? Machine else { throw SystemMachineError.memberMismatch }
        return machine
    }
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

    /// The author's struct of the box at `index`, whose machine is `Machine`.
    public func model<Machine: SystemMemberMachine>(_ index: Int, as _: Machine.Type) throws -> Machine.SystemModel {
        guard members.indices.contains(index) else { throw SystemMachineError.memberMismatch }
        return try members[index].machine(as: Machine.self)._systemModel()
    }
}

/// A member after one of its steps: its machine without the step's requests, and the requests.
struct SystemMemberStep: Sendable {
    let member: SystemMemberState
    let requests: [TransitionEffectObservation]
}

/// The steps of `machine` for its input `action`.
private func memberSteps<Machine: SystemMemberMachine>(of machine: Machine, for action: Machine.Action) throws
    -> [SystemMemberStep] {
    try machine._systemSteps(for: action).map {
        SystemMemberStep(member: SystemMemberState($0.member), requests: $0.requests)
    }
}

private extension TransitionEffectObservation.Argument {
    /// The value an action of the receiver takes the argument as.
    var formalValue: TLAValue {
        switch self {
        case .integer(let value): .int(value)
        case .string(let value): .string(value)
        case .boolean(let value): .bool(value)
        }
    }

    /// The argument's lanes, as the requests of a formal model hold them.
    var formalLanes: TLAValue {
        switch self {
        case .integer(let value): .tuple([.int(0), .int(value), .string(""), .bool(false)])
        case .string(let value): .tuple([.int(1), .int(0), .string(value), .bool(false)])
        case .boolean(let value): .tuple([.int(2), .int(0), .string(""), .bool(value)])
        }
    }
}

extension TransitionEffectObservation {
    var formalValue: TLAValue { .tuple([.string(signature), .tuple(arguments.map(\.formalLanes))]) }

    /// The effect's name without its argument labels: a wire names an effect by it.
    var baseName: Substring { signature.prefix { $0 != "(" } }
}

/// One box of a system: a member, or the model's own part, the box `self`. Its role and what the system asks of its
/// generated machine.
public struct SystemMember<Spec: SystemSpecification>: Sendable {
    typealias TemporalPredicate = @Sendable (SystemSnapshot, SystemSnapshot) throws -> Bool

    let role: String
    let checksDeadlock: Bool
    /// The member's claims, as the system names them.
    let properties: [Spec.Property]
    let invariantProperties: [Spec.Property]
    let reachabilityProperties: [Spec.Property]
    let formalPropertyNames: [Spec.Property: String]
    let propertyDisplayNames: [Spec.Property: String]
    let initial: @Sendable () throws -> [SystemMemberState]
    let violated: @Sendable (SystemMemberState, Set<Spec.Property>, Int) throws -> [Spec.Property]
    let reached: @Sendable (SystemMemberState, Set<Spec.Property>) throws -> [Spec.Property]
    let holdsConstraints: @Sendable (SystemMemberState) throws -> Bool
    let temporal: @Sendable (SystemMemberState, Set<Spec.Property>, Int) throws
        -> [Spec.Property: TemporalCondition<TemporalPredicate>]
    let fairness: @Sendable (SystemMemberState, Int) throws -> [MachineFairnessCondition<SystemSnapshot, Spec.Action>]
    let projection: @Sendable (SystemMemberState) throws -> [TLAStateProjection.Entry]
    /// The member's parts of a report, under `prefix` (the path of the system from the top model, with its dot).
    let describe: @Sendable (SystemMemberState, String) throws -> [String]
    /// The number of the member's inside steps: the steps it takes with no outside input.
    let insideStepCount: Int
    /// The member's steps for its inside step `number`, each with the system's action for it.
    let inside: @Sendable (SystemMemberState, Int) throws -> [(action: Spec.Action, step: SystemMemberStep)]
    /// The system's actions for the member's actions that may be inside steps. None for a member without inside steps.
    let candidates: @Sendable (SystemMemberState) throws -> [Spec.Action]
    /// The call of the system's action that is an inside step of the member: the member's call under its role.
    let formalCall: @Sendable (SystemMemberState, Spec.Action) throws -> FormalActionCall?

    /// The box `role` whose machine is `Machine`. `action` and `memberAction` name the box's inside steps in the system
    /// (the case of the system's `Action`) and take them back; `property` names the box's claims in the system (the
    /// case of the system's `Property`). The box's actions are inputs of the system only through its `Passthrough`
    /// lines.
    public init<Machine: SystemMemberMachine>(
        _: Machine.Type, role: String,
        action: @escaping @Sendable (Machine.Action) -> Spec.Action,
        memberAction: @escaping @Sendable (Spec.Action) -> Machine.Action?,
        property: @escaping @Sendable (Machine.Property) -> Spec.Property
    ) {
        self.role = role
        checksDeadlock = Machine.checksDeadlock
        insideStepCount = Machine._systemInsideStepCount
        properties = Machine.Property.allCases.map(property)
        invariantProperties = Machine.invariantProperties.map(property)
        reachabilityProperties = Machine.reachabilityProperties.map(property)
        var formalNames: [Spec.Property: String] = [:], displayNames: [Spec.Property: String] = [:]
        var claims: [Spec.Property: Machine.Property] = [:]
        for claim in Machine.Property.allCases {
            let formal = Machine.formalPropertyNames[claim] ?? String(describing: claim)
            formalNames[property(claim)] = PairedMachines.stepName(role: role, label: formal)
            displayNames[property(claim)] = role + "." + (Machine.propertyDisplayNames[claim] ?? formal)
            claims[property(claim)] = claim
        }
        formalPropertyNames = formalNames
        propertyDisplayNames = displayNames
        let memberClaims = claims
        @Sendable func own(_ checking: Set<Spec.Property>) -> Set<Machine.Property> {
            Set(checking.compactMap { memberClaims[$0] })
        }
        initial = {
            try Machine.initialMachines().map { SystemMemberState(try $0._systemStep().member) }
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
        holdsConstraints = { state in
            let machine = try state.machine(as: Machine.self)
            return try machine.assumptionsHold() && machine.satisfiesStateConstraint()
        }
        temporal = { state, checking, index in
            let selected = own(checking)
            guard !selected.isEmpty else { return [:] }
            var result: [Spec.Property: TemporalCondition<TemporalPredicate>] = [:]
            for (claim, condition) in try state.machine(as: Machine.self).temporalProperties(checking: selected) {
                result[property(claim)] = condition.map { predicate -> TemporalPredicate in
                    { current, next in
                        try predicate(current.members[index].machine(as: Machine.self).snapshot,
                            next.members[index].machine(as: Machine.self).snapshot)
                    }
                }
            }
            return result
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
                let changes: TemporalPredicate
                if let memberChanges = condition.changes {
                    changes = { current, next in
                        try memberChanges(current.members[index].machine(as: Machine.self).snapshot,
                            next.members[index].machine(as: Machine.self).snapshot)
                    }
                } else {
                    changes = { current, next in current.members[index] != next.members[index] }
                }
                return (name: role + "." + condition.name, isStrong: condition.isStrong,
                    matches: { memberStep($0).map(matches) ?? false }, changes: changes)
            }
        }
        projection = { state in
            let machine = try state.machine(as: Machine.self)
            return try machine.formalProjection(of: machine.snapshot).entries.map { entry in
                let name = PairedMachines.variableName(role: role, field: entry.token.description)
                guard let token = TLAStateProjection.Token(validating: name) else {
                    throw TLAStateProjectionDiagnostic.invalidKey(path: name)
                }
                return TLAStateProjection.Entry(token: token, value: entry.value)
            }
        }
        describe = { state, prefix in
            try state.machine(as: Machine.self)._systemDescription(at: prefix + role)
        }
        inside = { state, number in
            try state.machine(as: Machine.self)._systemInsideSteps(number).map { step in
                (action: action(step.action),
                 step: SystemMemberStep(member: SystemMemberState(step.member), requests: step.requests))
            }
        }
        candidates = { state in
            guard Machine._systemInsideStepCount > 0 else { return [] }
            return try state.machine(as: Machine.self).actionCandidates().map(action)
        }
        formalCall = { state, selected in
            guard let candidate = memberAction(selected) else { return nil }
            let call = try state.machine(as: Machine.self).formalCall(for: candidate)
            return FormalActionCall(name: PairedMachines.stepName(role: role, label: call.name), arguments: call.arguments)
        }
    }
}

/// One wire of a system: an effect of one member arrives as an action of a member.
public struct SystemWire<Spec: SystemSpecification>: Sendable {
    let sender: Int
    let effect: String
    let receiver: Int
    /// Whether a message the receiver refuses leaves the queue (`.discard`).
    let discards: Bool
    /// Whether a message the receiver refuses fails the built-in claim `NoUnacceptedMessage` (`.fail`).
    let fails: Bool
    let delivery: Spec.Action
    /// The step that drops a refused message, for a wire that `discards`.
    let discard: Spec.Action?
    /// The receiver's steps that take `message`. None when the receiver does not accept it.
    let deliver: @Sendable (SystemMemberState, TransitionEffectObservation) throws -> [SystemMemberStep]

    /// The action of the step that drops a refused message. `SystemScheduling` answers `.discard` only for a wire
    /// that `discards`, and `@TLAModel` gives every such wire its `discard` action; the delivery stands in for the others.
    var dropped: Spec.Action { discard ?? delivery }

    /// The receiver's steps that take the message at the front of the queue, `front`. None when the queue is empty or
    /// the receiver refuses the message.
    func receiverSteps(_ members: [SystemMemberState], front: TransitionEffectObservation?) throws
        -> [SystemMemberStep] {
        guard let front else { return [] }
        return try deliver(members[receiver], front)
    }

    /// A wire to an action without arguments. `payload` is the effect's `_Payload` function: it carries no values.
    /// `Sender` and `Receiver` are the machines of the boxes at the two ends.
    public init<Sender: SystemMemberMachine, Receiver: SystemMemberMachine>(
        from sender: Int, _: Sender.Type, effect: String, payload _: () -> Void,
        to receiver: Int, _: Receiver.Type, action: Receiver.Action,
        unaccepted: UnacceptedDelivery, delivery: Spec.Action, discard: Spec.Action?
    ) {
        self.sender = sender
        self.effect = effect
        self.receiver = receiver
        discards = unaccepted == .discard
        fails = unaccepted == .fail
        self.delivery = delivery
        self.discard = discard
        deliver = { state, message in
            guard message.arguments.isEmpty else { return [] }
            return try memberSteps(of: state.machine(as: Receiver.self), for: action)
        }
    }

    /// A wire whose effect carries values to an action with the same arguments in the same order. `payload` is the
    /// effect's `_Payload` function: Swift checks that it takes the values `action` takes.
    public init<Sender: SystemMemberMachine, Receiver: SystemMemberMachine, each Value>(
        from sender: Int, _: Sender.Type, effect: String, payload _: (repeat each Value) -> Void,
        to receiver: Int, _: Receiver.Type, action: DeliveryAction<Receiver.Action, repeat each Value>,
        unaccepted: UnacceptedDelivery, delivery: Spec.Action, discard: Spec.Action?
    ) {
        self.sender = sender
        self.effect = effect
        self.receiver = receiver
        discards = unaccepted == .discard
        fails = unaccepted == .fail
        self.delivery = delivery
        self.discard = discard
        let label = action.formalLabel
        deliver = { state, message in
            let machine = try state.machine(as: Receiver.self)
            let call = FormalActionCall(name: label, arguments: message.arguments.map(\.formalValue))
            var steps: [SystemMemberStep] = []
            for candidate in try machine.actionCandidates() {
                guard try machine.formalCall(for: candidate) == call else { continue }
                steps += try memberSteps(of: machine, for: candidate)
            }
            return steps
        }
    }
}

/// One `Passthrough` line of a system: an action of a member that is an outside input of the system, or an effect of
/// a member that leaves the system. Neither waits in a queue.
public struct SystemPassthrough<Spec: SystemSpecification>: Sendable {
    /// A passed-through action: the system's actions for it at a state of the member, each with the member's step,
    /// and the member's action in one of them.
    struct Input: Sendable {
        let steps: @Sendable (SystemMemberState) throws -> [(action: Spec.Action, step: SystemMemberStep)]
        let candidates: @Sendable (SystemMemberState) throws -> [Spec.Action]
        let memberAction: @Sendable (Spec.Action) -> (any Hashable & Sendable)?
        /// The member's arguments of the system's action, for its formal call. Nil for another action.
        let arguments: @Sendable (SystemMemberState, Spec.Action) throws -> [TLAValue]?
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
        input = Input(steps: { state in
            try memberSteps(of: state.machine(as: Machine.self), for: own).map { (action: system, step: $0) }
        }, candidates: { _ in [system] }, memberAction: memberAction, arguments: Self.arguments(Machine.self, memberAction))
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
        input = Input(steps: { state in
            let machine = try state.machine(as: Machine.self)
            return try candidates(machine).flatMap { own in
                try memberSteps(of: machine, for: own).map { (action: action(own), step: $0) }
            }
        }, candidates: { state in
            try candidates(state.machine(as: Machine.self)).map(action)
        }, memberAction: memberAction, arguments: Self.arguments(Machine.self, memberAction))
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

/// A claim of a system: an `@Invariant`, `@Reachable` or `@Temporal` property of the author's system struct.
public struct SystemClaim<Spec: SystemSpecification>: Sendable {
    enum Kind: Sendable {
        case invariant(@Sendable (Spec.Model) throws -> Bool)
        case reachable(@Sendable (Spec.Model) throws -> Bool)
        case temporal(@Sendable (Spec.Model) throws -> TemporalProperty)
    }

    let property: Spec.Property
    let name: String
    let kind: Kind

    public static func invariant(_ property: Spec.Property, name: String,
                                 _ holds: @escaping @Sendable (Spec.Model) throws -> Bool) -> Self {
        Self(property: property, name: name, kind: .invariant(holds))
    }

    public static func reachable(_ property: Spec.Property, name: String,
                                 _ holds: @escaping @Sendable (Spec.Model) throws -> Bool) -> Self {
        Self(property: property, name: name, kind: .reachable(holds))
    }

    /// The formula's shape must be the same at every state; its conditions read the state.
    public static func temporal(_ property: Spec.Property, name: String,
                                _ formula: @escaping @Sendable (Spec.Model) throws -> TemporalProperty) -> Self {
        Self(property: property, name: name, kind: .temporal(formula))
    }
}

/// A check of a system: the claims it selects, with what each is expected to do.
public struct SystemValidationScenario<Spec: SystemSpecification>: ModelValidationScenario {
    public typealias Machine = SystemMachine<Spec>
    public typealias Property = Spec.Property

    public let name: String
    public let displayName: String
    public let checkingMode: ValidationCheckingMode
    public let behavior: ModelBehavior
    public let expectations: [Property: ValidationExpectation]
    public let deadlockExpectation: ValidationExpectation?

    public static var modelDeclarationName: String { Spec.name }
    public var compilationIdentity: String { "system " + Spec.name }

    public var checking: ModelChecks<Property> {
        .init(properties: Set(expectations.keys), checkDeadlock: deadlockExpectation != nil)
    }

    public var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }

    public func initialMachines() throws -> [Machine] { try Machine.initialMachines() }

    public static func run(_ name: String, label: String? = nil, checking: Set<Property>,
                           expectingViolations: Set<Property> = [], deadlock: ValidationExpectation? = .satisfied,
                           checkingMode: ValidationCheckingMode = .exhaustive,
                           behavior: ModelBehavior = .specification) -> Self {
        Self(name: name, displayName: label ?? name, checkingMode: checkingMode, behavior: behavior,
            expectations: _nativeValidationExpectations(checking: checking, expectingViolations: expectingViolations),
            deadlockExpectation: deadlock)
    }
}
