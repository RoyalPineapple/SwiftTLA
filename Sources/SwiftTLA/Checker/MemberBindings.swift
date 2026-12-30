/// A model that a system can hold as a member: a model of `@Action` steps, a model with a `@Process`, or a wired model.
/// `@TLAModel` gives the conformance to every such model. A wiring line names a member's actions and effects through it.
public protocol SystemMemberModel: CheckableModel where _SwiftTLACheckerSubject: SystemMemberMachine {
    /// Bind process families to a newly inserted value. The checked
    /// declaration knows whether the receiver has indexed frames.
    @_documentation(visibility: internal)
    mutating func _swiftTLAStartCopy()
}

/// The machine of a member of a system. A member has inputs (its actions, which the system passes through or wires
/// to), effects (its requests, which the system wires, passes through or ignores) and inside steps: the steps it takes
/// with no outside input. A model of `@Action` steps has no inside step; `@TLAModel` gives it the conformance and the
/// defaults below give it the rest. A model with a `@Process` has one inside step for each turn of its process, which
/// its generated machine declares. A wired model (`SystemSnapshot`) has its deliveries and its members' inside steps.
public protocol SystemMemberMachine: StateMachine {
    associatedtype Configuration: GeneratedModelConfiguration
    /// Process obligations exist before a dictionary has any live copies.
    /// Only projection predicates read the concrete before/after values.
    @_documentation(visibility: internal)
    static func _memberFairness(configuration: Configuration, pools: MemberIDPools) throws -> [MachineFairnessCondition<Identity, Action>]
    /// Select only the saved start of a physical role during isolated crash recovery.
    @_documentation(visibility: internal)
    static func _recordedMember(_ saved: TLAStateProjection, configuration: Configuration,
                                binding: SystemLinkReference.Start) throws -> Self?
    /// Names in the flat formal projection, available even if no live value exists.
    @_documentation(visibility: internal)
    static var _formalFieldNames: [String] { get }
    /// The first fixed predicate that requires an actual generated leaf value, if any.
    @_documentation(visibility: internal)
    static var _firstFixedAssumption: String? { get }
    /// Swift checks any unhandled member against this family's declared effects.
    associatedtype SystemEffects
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
    static var _hasReplies: Bool { get }
    static func _hasReply(_ action: Action) -> Bool
    /// The machine after a step without the requests the step made, and those requests, in order.
    @_documentation(visibility: internal)
    func _systemStep() throws -> (member: Self, requests: [TransitionEffectObservation])
    @_documentation(visibility: internal)
    func _visitSystemInside(_ number: Int, for selected: Action?, resuming cursor: _AuthoredCursor?,
                            services: ServiceCalls?, room: () throws -> Bool,
                            _ visit: (MachineOutcome<Self>) throws -> Bool) throws
    /// The author's struct at this state, for the claims of a system.
    @_documentation(visibility: internal)
    func _systemModel() throws -> SystemModel
    /// The author's struct for a step. Loading a member here must not evaluate the member's other turns.
    @_documentation(visibility: internal)
    func _systemModelForStep() throws -> SystemModel
    /// A delivered input must reserve the receiver's own outgoing links before the driver runs it.
    @_documentation(visibility: internal)
    func _hasDeliveryRoom(_ action: Action) throws -> Bool
    /// The machine at the state that `model` holds, without requests. What the struct does not hold, such as the
    /// queues of a wired model, stays as it is here. A step of an own action of a model holding this one stores the
    /// member back this way.
    @_documentation(visibility: internal)
    func _systemStored(_ model: SystemModel) throws -> Self
    /// Reconstructs a report view from a complete value, with no machine template.
    static func _ownedProjection(_ model: SystemModel, binding: SystemLinkReference.Start) throws -> Self
    /// Bind supplied links to an existing dictionary caller during model materialization.
    @_documentation(visibility: internal)
    static func _bindCaller<Caller>(_ model: inout SystemModel, id: MemberID<Caller>)
    /// The member's state for a report, each part under its path from the top model: `home.phone: ...`.
    @_documentation(visibility: internal)
    func _systemDescription(at path: String) throws -> [String]
    /// Whether the model is idle: no message waits on a wire at any depth inside it, and none of its inside steps is
    /// enabled. A model of `@Action` steps is always idle; a model with a `@Process` is idle when no turn can run.
    var isIdle: Bool { get throws }
    @_documentation(visibility: internal)
    func isIdle(reading query: _AuthoredCursor.Query) throws -> Bool
    /// The inside steps that each `@Linked` member's actor takes, at any depth, one set for each member: see
    /// `SystemSnapshot._systemLinkedRunners`.
    @_documentation(visibility: internal)
    static var _systemLinkedRunners: [Set<Int>] { get }
    /// The deliveries of `@Linked` members' outputs to `@Outputs` methods, at any depth: see
    /// `SystemSnapshot._systemAnswerSteps`.
    @_documentation(visibility: internal)
    static var _systemAnswerSteps: Set<Int> { get }
    /// The dictionary members at any depth inside the model, by name and the model of their copies.
    @_documentation(visibility: internal)
    static var _systemCopyRoles: [(role: String, model: ObjectIdentifier)] { get }
}

/// A model of `@Action` steps: no inside step, each step through its own generated step, one part in a report.
extension SystemMemberMachine {
    /// Both the generated owned start and a mounted link bind a single
    /// level of copy IDs. Check the declaration even if no copy exists.
    @_documentation(visibility: internal)
    public static func _requireOwnedCopyStart(role: String) throws {
        guard _systemCopyRoles.isEmpty else {
            throw ModelCompositionError.copiesNotBuilt(role, "nested dictionaries of copies")
        }
    }

    public static func _recordedMember(_: TLAStateProjection, configuration _: Configuration,
                                       binding _: SystemLinkReference.Start) throws -> Self? { nil }

    public static var _systemInsideStepCount: Int { 0 }

    public func _systemModelForStep() throws -> SystemModel { try _systemModel() }
    public static func _ownedProjection(_: SystemModel, binding _: SystemLinkReference.Start) throws -> Self {
        throw ModelCompositionError.missingBinding(Self.self, "owned projection")
    }

    public static var _inputNames: [String: String] { [:] }
    public static var _embeddedPosition: (field: String, constant: String?)? { nil }
    public static var _embeddedLocals: [String: Bool] { [:] }
    public static var _compiledSwiftDigest: String? { ReductionIdentity.digest(SystemModel.self) }
    public func _reductionConfiguration() throws -> TLAStateProjection? { nil }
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

    public func _visitSystemInside(_: Int, for _: Action?, resuming _: _AuthoredCursor?,
                                   services _: ServiceCalls?, room _: () throws -> Bool,
                                   _ visit: (MachineOutcome<Self>) throws -> Bool) throws {}

    /// Stop the domain walk as soon as the visitor stops.
    @_documentation(visibility: internal)
    public func _visitSystemTurn(for selected: Action?, resuming cursor: _AuthoredCursor?,
                                 room: () throws -> Bool, current: (Action) throws -> Bool,
                                 _ visit: (MachineOutcome<Self>) throws -> Bool,
                                 _ isTurn: (Action) -> Bool) throws {
        try visitBindingsAtSite(actionCandidates(), picking: selected == nil ? cursor?.picker : nil, matching: {
            isTurn($0) && (selected == nil || selected == $0)
        }) { candidate in
            guard try room() else {
                if try current(candidate) { return try visit(.capacityRejected(candidate)) }
                return true
            }
            var more = true
            try visitOutcomes(for: candidate, resuming: cursor) { event in
                more = try visit(event)
                return more
            }
            return more
        }
    }

    @_documentation(visibility: internal)
    public func _visitSystemTurn(of turn: Action, for selected: Action?, resuming cursor: _AuthoredCursor?, room: () throws -> Bool,
                                 current: @autoclosure () -> Bool, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        guard selected == nil || selected == turn else { return }
        guard try room() else {
            if current() { _ = try visit(.capacityRejected(turn)) }
            return
        }
        try visitOutcomes(for: turn, resuming: cursor, visit)
    }

    public func _systemDescription(at path: String) throws -> [String] {
        [path + ": " + (try describeForReport(snapshot))]
    }

    /// No wire is inside the model: it is idle when none of its inside steps, the turns of its process, can run, as
    /// the engine model `SystemScheduling` decides.
    public var isIdle: Bool {
        get throws { try isIdle(reading: .observation) }
    }

    public func isIdle(reading _: _AuthoredCursor.Query) throws -> Bool {
        try localIdle(inspected: [:])
    }

    func localIdle(inspected: [Int: Bool], resuming cursor: _AuthoredCursor? = nil,
                   record: (Int, Bool) -> Void = { _, _ in }) throws -> Bool {
        let enabled = try (1..<Self._systemInsideStepCount + 1).filter { number in
            if let known = inspected[number] { return known }
            var found = false
            try _visitSystemInside(number, for: nil, resuming: cursor, services: nil, room: { true }) { event in
                if case .step = event { found = true }
                return true
            }
            record(number, found)
            return found
        }
        return SystemScheduling.isIdle(length: [], enabled: enabled, membersIdle: true)
    }
}

/// The machine of a member without a Configuration: its starts need nothing from the model holding it. A member with
/// a Configuration supplies `_ConfiguredStarts`, and the model holding it builds that Configuration from its own.
public protocol UnconfiguredSystemMemberMachine: SystemMemberMachine where Configuration == EmptyModelConfiguration {
    static func initialMachines() throws -> [Self]
    static func _memberStarts(binding: SystemLinkReference.Start, checking: inout _FixedConfiguration?) throws -> [Self]
}

extension UnconfiguredSystemMemberMachine {
    public static func _memberStarts(binding _: SystemLinkReference.Start, checking _: inout _FixedConfiguration?) throws -> [Self] {
        try initialMachines()
    }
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

    func machine<Machine: SystemMemberMachine>(as _: Machine.Type, role: @autoclosure () -> String = "member") throws -> Machine {
        guard let base else { throw ModelCompositionError.expectedSingle(role: role()) }
        guard let machine = base as? Machine else {
            throw ModelCompositionError.typeMismatch(role(), Machine.self, type(of: base))
        }
        return machine
    }

    /// The copies of a dictionary member whose machine is `Machine`, by id number in increasing order.
    func copies<Machine: SystemMemberMachine>(as _: Machine.Type, role: String = "member") throws -> [(number: Int, machine: Machine)] {
        guard base == nil else { throw ModelCompositionError.expectedCopies(role: role) }
        return try copies.map { copy in
            guard let machine = copy.machine as? Machine else {
                throw ModelCompositionError.typeMismatch("\(role)[\(copy.number)]", Machine.self, type(of: copy.machine))
            }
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

    mutating func post(_ request: _AuthoredRequest, at place: Int?, role: String, includePosts: Bool) throws
        -> (outputs: [TransitionEffectObservation], posts: [_WirePost]) {
        let subject = place.map { copies[$0].machine } ?? base
        guard let owner = subject as? any LinkedProvider else { throw ModelCompositionError.requestInsideWiredMember }
        let result = try owner.posting([request], includePosts: includePosts)
        let path: String
        if let place {
            let number = copies[place].number
            copies[place] = SystemMemberCopy(number: number, machine: result.member)
            guard !result.posts.isEmpty else { return (result.outputs, []) }
            func name<M: SystemMemberMachine>(_: M) -> String { MemberID<M.SystemModel>(number: number).description }
            path = role + "[" + name(result.member) + "]"
        } else {
            self = SystemMemberState(result.member)
            path = role
        }
        return (result.outputs, result.posts.map { $0.under(path) })
    }

    func driver(for copy: Int?) -> (any PhysicalDriver)? {
        guard let copy else { return driver }
        return copies.first { $0.number == copy }?.driver
    }

    /// Reuse an installed driver by role and ID. A process can change its
    /// receiver without consuming either FIFO. A new copy starts empty.
    mutating func installDrivers<Spec: SystemSpecification>(
        at box: Int, from before: Self?, on layout: @autoclosure () -> SystemRoutes<Spec>
    ) throws {
        func bind(_ subject: any SystemMemberMachine, copy: Int?) throws -> (any PhysicalDriver)? {
            if let current = before?.driver(for: copy) { return try current.replacingReceiver(subject) }
            let routes = layout()
            return try routes.receiver(for: box, copy: copy)?.start(subject, with: routes.wires)
        }
        if let base {
            if before == nil || driver == nil { driver = try bind(base, copy: nil) }
            return
        }
        for index in copies.indices where before == nil || copies[index].driver == nil {
            copies[index].driver = try bind(copies[index].machine, copy: copies[index].number)
        }
    }

    mutating func updateDriver(for copy: Int?, role: @autoclosure () -> String,
                               _ transform: (any SystemMemberMachine, (any PhysicalDriver)?) throws -> any PhysicalDriver) throws {
        if let copy, let index = copies.firstIndex(where: { $0.number == copy }) {
            copies[index].driver = try transform(copies[index].machine, copies[index].driver)
        } else if copy == nil, let base {
            driver = try transform(base, driver)
        } else {
            if let copy { throw ModelCompositionError.missingCopy(role: role(), id: String(copy)) }
            throw ModelCompositionError.expectedSingle(role: role())
        }
    }

    /// Local turns settle idleness for a leaf or an entirely owned subtree.
    /// A nested network also owes a check of its own queues.
    var turnsDecideIdleness: Bool {
        func local(_ member: any SystemMemberMachine) -> Bool {
            member is any ModelDefinition || (member as? any ScheduledSystem)?.owned != nil
        }
        if let base { return local(base) }
        return copies.allSatisfy { local($0.machine) }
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
    let observed: (wires: [(member: Int, output: Bool, copy: TLAValue?, count: Int)], readiness: LinkedReadiness?)?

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
         wires: [(member: Int, output: Bool, copy: TLAValue?, count: Int)], readiness: LinkedReadiness?) {
        self.members = members
        self.configuration = configuration
        self.owner = owner
        leases = LinkedLeases()
        child = [:]
        supplied = nil
        observed = (wires: wires, readiness: readiness)
    }

    /// The model's own Configuration, as the generated `load` builds the author's struct with it.
    public func _configuration<Configuration>(as _: Configuration.Type) throws -> Configuration {
        guard let configuration = configuration.value as? Configuration else {
            throw ModelCompositionError.typeMismatch("owner configuration", Configuration.self, type(of: self.configuration.value))
        }
        return configuration
    }

    /// Whether the model is idle, for a claim; nil for a step.
    public var _isIdle: Bool? { observed?.readiness?.isIdle }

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

    private func load<Machine: SystemMemberMachine>(_ machine: Machine, at role: WireStorage.Role) throws -> Machine.SystemModel {
        guard let readiness = observed?.readiness else { return try machine._systemModelForStep() }
        if let snapshot = machine as? any ScheduledSystem, var root = snapshot.owned {
            let sites = readiness.children[role] ?? [:]
            root._observeOwned(try snapshot.observe(root, inspected: sites, reading: .observation))
            guard let model = root as? Machine.SystemModel else {
                throw ModelCompositionError.typeMismatch("member \(role)", Machine.SystemModel.self, type(of: root))
            }
            return model
        }
        return try machine._systemModel()
    }

    /// The author's struct of the box at `index`, whose machine is `Machine`.
    public func model<Machine: SystemMemberMachine>(_ index: Int, as _: Machine.Type) throws -> Machine.SystemModel {
        try project(index, as: Machine.self) { try load($0, at: .init(index: index, copy: nil)) }
    }

    private func project<Machine: SystemMemberMachine, Value>(
        _ index: Int, as _: Machine.Type, role: String? = nil, _ read: (Machine) throws -> Value
    ) throws -> Value {
        guard members.indices.contains(index) else {
            throw ModelCompositionError.missingMember(index: index, available: members.count)
        }
        return try read(members[index].machine(as: Machine.self, role: role ?? "member \(index)"))
    }

    /// The enclosing value retains its own control and settings while child machines advance.
    @_documentation(visibility: internal)
    public func _root<Model>(as _: Model.Type) throws -> Model {
        guard let owner else { throw ModelCompositionError.missingOwner(expected: String(reflecting: Model.self)) }
        guard let model = owner.value as? Model else {
            throw ModelCompositionError.typeMismatch("owner", Model.self, type(of: owner.value))
        }
        return model
    }

    @_documentation(visibility: internal)
    public func _door<Member: SystemMemberModel & Model>(
        _ index: Int, of _: Member.Type, role: String
    ) throws -> LinkedDoor<Member> {
        try project(index, as: _CheckedSubject<Member>.self, role: role) {
            try LinkedDoor(bound: $0, role: .member(index, role), queues: installing[.init(index: index, copy: nil)],
                           current: members[index].driver)
        }
    }

    @_documentation(visibility: internal)
    public func _doors<Member: SystemMemberModel & Model>(
        _ index: Int, of _: Member.Type, role: String
    ) throws -> LinkedCopies<Member> {
        guard members.indices.contains(index) else {
            throw ModelCompositionError.missingMember(index: index, available: members.count)
        }
        guard members[index].base == nil else { throw ModelCompositionError.expectedCopies(role: role) }
        var bound: [MemberID<Member>: LinkedDoor<Member>] = [:]
        for copy in members[index].copies {
            guard let subject = copy.machine as? _CheckedSubject<Member> else {
                throw ModelCompositionError.typeMismatch("\(role)[\(copy.number)]", _CheckedSubject<Member>.self, type(of: copy.machine))
            }
            let pair = installing[.init(index: index, copy: copy.number)]
            bound[MemberID(number: copy.number)] = try LinkedDoor(bound: subject, role: .member(index, role), queues: pair,
                                                                 current: copy.driver)
        }
        return LinkedCopies(bound: bound, role: .member(index, role))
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
        case .required: throw ModelCompositionError.unresolvedLink(door.role)
        }
    }

    private func install<Machine: SystemMemberMachine>(
        _ model: Machine.SystemModel, as _: Machine.Type, at index: Int, bindings: [SystemLinkReference]
    ) throws -> Machine {
        let names = Set(bindings.filter { $0.box == index }.map(\.requirement))
        return try Machine._ownedProjection(model, binding: .init(supplied: names, pools: configuration.pools))
    }

    private func project<Machine: SystemMemberMachine>(
        _ index: Int, copy: Int?, as _: Machine.Type, _ model: Machine.SystemModel
    ) throws -> Machine {
        let role = WireStorage.Role(index: index, copy: copy)
        guard let storage = child[role] else {
            return try install(model, as: Machine.self, at: index, bindings: supplied ?? [])
        }
        guard let provider = Machine.self as? any LinkedProvider.Type,
              let restored = try provider.mounting(model, on: storage) as? Machine else {
            throw ModelCompositionError.missingBinding(Machine.self, "mount member \(index), copy \(String(describing: copy))")
        }
        return restored
    }

    /// The box at `index`, whose machine is `Machine`, at the state that `model` holds.
    public func stored<Machine: SystemMemberMachine>(_ index: Int, as _: Machine.Type, _ model: Machine.SystemModel) throws
        -> SystemMemberState {
        if members.isEmpty { return SystemMemberState(try project(index, copy: nil, as: Machine.self, model)) }
        guard members.indices.contains(index) else {
            throw ModelCompositionError.missingMember(index: index, available: members.count)
        }
        return SystemMemberState(try members[index].machine(as: Machine.self, role: "member \(index)")._systemStored(model))
    }
}

extension SystemModels {
    /// The author's structs of the copies at `index`, a dictionary member whose machine is `Machine`, by id.
    public func copies<Machine: SystemMemberMachine>(_ index: Int, as _: Machine.Type) throws
        -> [MemberID<Machine.SystemModel>: Machine.SystemModel] {
        try mapCopies(index, as: Machine.self) { id, machine in
            var model = try load(machine, at: .init(index: index, copy: id.number))
            Machine._bindCaller(&model, id: id)
            return model
        }
    }

    /// A linked copy takes its own step. Its enclosing box addresses the
    /// outputs of that step with the copy's ID, including any supplied sends.
    @_documentation(visibility: internal)
    public func _linkedCopies<Machine: SystemMemberMachine>(_ index: Int, as _: Machine.Type) throws
        -> [MemberID<Machine.SystemModel>: Machine.SystemModel] {
        try mapCopies(index, as: Machine.self) { id, machine in
            try load(machine, at: .init(index: index, copy: id.number))
        }
    }

    private func mapCopies<Machine: SystemMemberMachine, Value>(
        _ index: Int, as _: Machine.Type, _ read: (MemberID<Machine.SystemModel>, Machine) throws -> Value
    ) throws -> [MemberID<Machine.SystemModel>: Value] {
        guard members.indices.contains(index) else {
            throw ModelCompositionError.missingMember(index: index, available: members.count)
        }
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
        guard members.isEmpty || members.indices.contains(index) else {
            throw ModelCompositionError.missingMember(index: index, available: members.count)
        }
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
            case .required: throw ModelCompositionError.unresolvedLink(door.role)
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
        guard members.indices.contains(index) else {
            throw ModelCompositionError.missingMember(index: index, available: members.count)
        }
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

extension SystemSpecification where Configuration == EmptyModelConfiguration {
    public static func _refinementConfiguration(of _: Model) -> Configuration { .init() }
}

extension SystemSnapshot {
    init(owned value: any _LinkedComposable, configuration: SystemConfiguration) {
        // Events live until the turn publishes. A restored business value
        // never carries an earlier publication into its next action.
        var stored = value
        stored._drainOwnedOutputs()
        let storage = WireStorage(leases: LinkedLeases(), configuration: configuration)
        self.init(owner: NetworkOwner(stored), transport: storage)
    }

    /// The absence of an owned root is a property of the declaration. An error
    /// building a supported root must propagate, never retry via network startup.
    static func ownedStarts(configuration: Spec.Configuration, pools: MemberIDPools,
                            checking: inout _FixedConfiguration?) throws -> [Self]? {
        guard !Spec._hasLinkedMembers else { return nil }
        let starts = try Spec._ownedInitialValues(configuration: configuration, checking: &checking)
        let carried = SystemConfiguration(value: configuration, pools: pools)
        return try starts.map { start in
            guard let value = start as? any _LinkedComposable else {
                throw ModelCompositionError.missingBinding(Spec.Model.self, "owned execution")
            }
            return Self(owned: value, configuration: carried)
        }
    }

    public static func _ownedProjection(_ model: Spec.Model, binding: SystemLinkReference.Start) throws -> Self {
        guard requiredLinks == binding.supplied else { throw ModelCompositionError.unresolvedLink(Spec.name) }
        let configuration = SystemConfiguration(value: Spec._refinementConfiguration(of: model), pools: binding.pools)
        if !Spec._hasLinkedMembers {
            guard let value = model as? any _LinkedComposable else {
                throw ModelCompositionError.missingBinding(Spec.Model.self, "owned execution")
            }
            return Self(owned: value, configuration: configuration)
        }

        // A newly inserted copy has already run its own initializer. Bind
        // those exact values and empty endpoints without enumerating starts.
        let context = SystemModels(members: [], configuration: configuration, supplied: Spec._bindings)
        let members = try Self.installingDrivers(in: Spec.store(model, into: context), from: nil)
        return try Self(loading: SystemModels(members: members, configuration: configuration, owner: NetworkOwner(model)))
    }
}

extension SystemMemberMachine where SystemModel == Self {
    public func _systemModel() throws -> Self { self }
    public func _hasDeliveryRoom(_: Action) -> Bool { true }
    public func _systemStored(_ model: Self) throws -> Self { model }

    // Leaf values already carry their process controls. The emitter supplies the
    // witnesses that additionally capture or drain a step's ordered outputs.
    public static func _ownedProjection(_ model: Self, binding _: SystemLinkReference.Start) throws -> Self { model }
}

extension _LinkedComposable {
    mutating func _drainOwnedOutputs() { _said.removeAll(keepingCapacity: true) }
}

/// A nested holder exposes only its own inputs and outputs to its parent.
extension SystemSnapshot: SystemMemberMachine {
    /// This holder's own declarations have been read during its start assembly.
    public static var _firstFixedAssumption: String? { nil }

    @_documentation(visibility: internal)
    public func _reductionConfiguration() throws -> TLAStateProjection? { try configuration.formalParameters() }

    @_documentation(visibility: internal)
    public static var _inputNames: [String: String] {
        Dictionary(uniqueKeysWithValues: Spec._ownerInputs.values.map { ($0, $0) })
    }

    public typealias SystemModel = Spec.Model

    /// Whether a caller awaits an answer to `action`: an own action that returns a value, as its own machine says.
    public static func _hasReply(_ action: Action) -> Bool {
        Spec._ownAction(action).map(Spec._ownerReplies) ?? false
    }

    public typealias SystemEffects = Spec.SystemEffects

    /// A system's state holds no requests: the requests of its steps are their outputs.
    public func _systemStep() throws -> (member: Self, requests: [TransitionEffectObservation]) {
        (member: self, requests: [])
    }

    /// The dictionary members at every depth, each by its path from this model (`kitchen.cooks`) and the model of its
    /// copies, which `#check` bounds.
    public static var _systemCopyRoles: [(role: String, model: ObjectIdentifier)] {
        Spec.members.flatMap(\.copyRoles)
    }

    public func _visitSystemInside(_ number: Int, for selected: Action?, resuming cursor: _AuthoredCursor?,
                                   services: ServiceCalls?, room: () throws -> Bool,
                                   _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        try visitSite(number, on: row, for: selected, resuming: cursor, services: services, room: room, visit)
    }

    public func _systemModel() throws -> Spec.Model {
        try _systemModel(reading: .observation)
    }

    func _systemModel(reading query: _AuthoredCursor.Query) throws -> Spec.Model {
        try Self.model(at: snapshot, reading: query)
    }

    /// Only a claim reads `isIdle`. Probing it here would take the member's turns again and
    /// attribute a failed turn to whichever input loaded the holder.
    public func _systemModelForStep() throws -> Spec.Model {
        guard let value = owner.value as? Spec.Model else {
            throw ModelCompositionError.typeMismatch("owner", Spec.Model.self, type(of: owner.value))
        }
        return value
    }

    /// Each box stored back from the struct; the queues stay. An own action of a model holding this one may change
    /// this model's state by calling one of this model's own actions.
    public func _systemStored(_ model: Spec.Model) throws -> Self {
        if snapshot.owned != nil {
            guard let value = model as? any _LinkedComposable else {
                throw ModelCompositionError.missingBinding(Spec.Model.self, "owned execution")
            }
            return Self(owned: value, configuration: snapshot.settings)
        }
        let models = snapshot.installed
        return try restoring(NetworkOwner(model), members: Spec.store(model, into: models), from: models.members)
    }

    public static func _bindCaller<Caller>(_ model: inout Spec.Model, id: MemberID<Caller>) {
        Spec.bindCaller(&model, id: id)
    }

    public func _systemDescription(at path: String) throws -> [String] {
        try Self.describe(snapshot, prefix: path + ".")
    }
}
