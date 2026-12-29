// SystemMachine binds the authored owner to its live member IDs, directed
// routes and delivery sites. Every physical receiver holds one Driver with
// its typed Mailboxes. The owner and its children commit their effects in
// order. A check visits each legal binding. A live run uses LiveExecution
// and SystemScheduling to select from the same operations.
//
// SystemMembers supplies the typed member and wire dispatch. The checking
// extension exposes claims, fairness and report projections.

/// Keep the concrete root once. Identity visits its fields directly, even
/// when the client supplies a different Equatable or Hashable conformance.
final class NetworkOwner: Hashable, Sendable {
    let value: any _HeldFields
    init(_ model: any _HeldFields) { value = model }

    func matches<Model: _HeldFields>(_ model: Model) -> Bool {
        guard type(of: value) == Model.self, let stored = value as? Model else { return false }
        return _HeldKey(stored) == _HeldKey(model)
    }

    // A pending claim and its source share this immutable value. Descending
    // through every held child again here can exhaust a Swift task's stack.
    static func == (left: NetworkOwner, right: NetworkOwner) -> Bool {
        left === right || left.matches(right.value)
    }

    func hash(into hasher: inout Hasher) {
        func combine<Model: _HeldFields>(_ model: Model) { hasher.combine(_HeldKey(model)) }
        combine(value)
    }
}

extension Mailbox: Equatable where Element: Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.capacity == rhs.capacity && lhs.pending == rhs.pending
    }
}

extension Mailbox: Hashable where Element: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(capacity)
        hasher.combine(pending)
    }
}

/// Type erasure at the heterogeneous wire list. Storage stays in the
/// authored Mailbox, including when a holder has several receiver types.
protocol WireMailbox: Sendable {
    var count: Int { get }
    var capacity: Int { get }
    func hasRoom(for count: Int) -> Bool
    func resized(to capacity: Int) -> any WireMailbox
}

extension Mailbox: WireMailbox {
    var count: Int { pending.count }
    func resized(to capacity: Int) -> any WireMailbox { Self(capacity: capacity, pending: pending) }
}

/// Transport belonging to an owned subtree. The subtree's value lives in
/// the authoring struct. Keep only the pending calls and id pools
/// that the struct cannot represent. Linked doors retain their own bound
/// subjects and therefore need no entry here.
struct WireStorage: Sendable {
    struct Role: Hashable, Sendable {
        let index: Int
        let copy: Int?
    }
    let leases: LinkedLeases
    let configuration: SystemConfiguration
    var child: [Role: WireStorage] = [:]
}

private typealias WireLabels = (capacity: Int, pending: LazyMapSequence<Range<Int>, TransitionEffectObservation>)

extension SystemSpecification {
    static func queues(_ parts: [SystemMemberState]) -> [any WireMailbox] {
        var projected: [any WireMailbox] = []
        for wire in wires {
            func append(_ mailboxes: DriverQueues?) {
                guard let queue = wire.carried == nil ? mailboxes?.outbox : mailboxes?.inbox else {
                    preconditionFailure("An installed receiver must own the declared mailbox")
                }
                projected.append(queue)
            }
            let part = parts[wire.linkedMember]
            if wire.bind == nil { append(part.driver?.queues) } else { for copy in part.copies { append(copy.driver?.queues) } }
        }
        return projected
    }

    /// The owner's typed field walk already includes each owned value, its
    /// process frames and copy IDs. Only a linked receiver or a subtree
    /// mounting its own links carries additional state beyond that walk.
    fileprivate static func linkedParts(_ parts: [SystemMemberState]) -> some Sequence<SystemMemberState> {
        let roles = members
        return parts.indices.lazy.filter { roles[$0].hasTransport }.map { parts[$0] }
    }

    fileprivate static func labels(_ parts: [SystemMemberState], _ storage: WireStorage) -> [WireLabels] {
        let wires = SystemMachine<Self>.wires(for: parts)
        let queues = queues(parts)
        precondition(wires.count == queues.count)
        return zip(wires, queues).map { wire, queue in
            (queue.capacity, (0..<queue.count).lazy.map { index in
                do {
                    return storage.leases.project(try wire.read(queue, index, storage.leases))
                } catch {
                    preconditionFailure("An admitted wire lost its message: \(error)")
                }
            })
        }
    }
    fileprivate static func installed(_ owner: NetworkOwner, _ storage: WireStorage) throws -> [SystemMemberState] {
        let models = SystemModels(members: [], configuration: storage.configuration, owner: owner, child: storage.child)
        return try store(models._root(as: Model.self), into: models)
    }

    fileprivate static func mount(_ parts: [SystemMemberState]) -> [WireStorage.Role: WireStorage] {
        var result: [WireStorage.Role: WireStorage] = [:]
        let roles = members
        for (index, part) in parts.enumerated() where !roles[index].isLinked && roles[index].provider != nil {
            if let nested = part.base as? any LinkedProvider {
                result[.init(index: index, copy: nil)] = nested.transport
            }
            for copy in part.copies {
                if let nested = copy.machine as? any LinkedProvider {
                    result[.init(index: index, copy: copy.number)] = nested.transport
                }
            }
        }
        return result
    }
}

/// One root value per system. Member lists are projections used by the
/// selected input, process, claim or report. No snapshot owns a second tree.
public struct SystemSnapshot: Hashable, Sendable {
    private(set) var owner: NetworkOwner
    private let specification: any SystemSpecification.Type
    private(set) var transport: WireStorage

    /// A declared network can have no wires in a particular state, e.g.
    /// an empty family. Only entirely owned trees use the direct turn path.
    var owned: (any _LinkedComposable)? {
        guard !specification._hasLinkedMembers else { return nil }
        guard let model = owner.value as? any _LinkedComposable else {
            preconditionFailure("An owned start must supply a model with turns")
        }
        return model
    }

    var installed: SystemModels {
        SystemModels(members: members, configuration: configuration, owner: owner, leases: leases)
    }

    var models: SystemModels {
        var models = installed
        models.queues = specification.queues(models.members)
        return models
    }

    var members: [SystemMemberState] {
        do {
            return try specification.installed(owner, transport)
        } catch {
            preconditionFailure("An installed root must project its declared members: \(error)")
        }
    }

    mutating func install(_ parts: [SystemMemberState]) throws {
        guard specification._hasLinkedMembers else { throw SystemMachineError.memberMismatch }
        owner = try specification.updatedOwner(owner, parts, configuration, queues: physicalQueues)
        transport.child = specification.mount(parts)
    }

    init(_ spec: any SystemSpecification.Type, owner: NetworkOwner, transport: WireStorage) {
        self.owner = owner
        self.specification = spec
        self.transport = transport
    }

    var physicalQueues: [any WireMailbox] { specification.queues(members) }
    var leases: LinkedLeases { transport.leases }
    var configuration: SystemConfiguration { transport.configuration }

    // Local ticket allocation order must not create new graph states.
    // Hash and compare in place. Only diagnostics materialize whole queues.
    private func labels(_ parts: [SystemMemberState]) -> [WireLabels] {
        guard specification._hasLinkedMembers else { return [] }
        return specification.labels(parts, transport)
    }

    var queues: [Mailbox<TransitionEffectObservation>] {
        guard specification._hasLinkedMembers else { return [] }
        return queues(for: members)
    }

    func queues(for members: [SystemMemberState]) -> [Mailbox<TransitionEffectObservation>] {
        labels(members).map { Mailbox(capacity: $0.capacity, pending: Array($0.pending)) }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        let linked = lhs.specification._hasLinkedMembers
        guard linked == rhs.specification._hasLinkedMembers, lhs.owner == rhs.owner else { return false }
        if !linked { return true }
        let left = lhs.members, right = rhs.members
        guard lhs.specification.linkedParts(left).elementsEqual(rhs.specification.linkedParts(right)) else { return false }
        return lhs.labels(left).elementsEqual(rhs.labels(right)) {
            $0.capacity == $1.capacity && $0.pending.elementsEqual($1.pending)
        }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(owner)
        if specification._hasLinkedMembers {
            let parts = members
            for part in specification.linkedParts(parts) { hasher.combine(part) }
            let queues = labels(parts)
            hasher.combine(queues.count)
            for queue in queues {
                hasher.combine(queue.capacity)
                hasher.combine(queue.pending.count)
                for message in queue.pending { hasher.combine(message) }
            }
        }
    }
}

/// A system's own Configuration as its snapshot keeps it: equal to any other, because one machine never changes it.
struct SystemConfiguration: Hashable, Sendable {
    let value: any Sendable
    /// The pool of ids of each dictionary member, by its model: how many ids a check takes an id parameter over.
    /// Empty when the model runs: the app makes its own ids.
    var pools = MemberIDPools()

    static func == (_: Self, _: Self) -> Bool { true }
    func hash(into _: inout Hasher) {}
}

/// The machine of a system: its boxes and its queues. Checked, it takes every order of the boxes' own steps and of
/// the deliveries on the wires. Run, it takes the order `SystemScheduling` picks.
public struct SystemMachine<Spec: SystemSpecification>: StateMachine {
    public typealias Action = Spec.Action
    public typealias Property = Spec.Property

    /// For each wire, the number of messages its queue holds: its `capacity:`, or 1.
    public static var capacities: [Int] { Spec.wires.map(\.capacity) }

    public internal(set) var snapshot: SystemSnapshot
    var wires: [SystemWire<Spec>] { snapshot.owned == nil ? shape(for: snapshot.members).wires : [] }
    var layout: SystemStepLayout { schedulingLayout(identifying: false) }

    func schedulingLayout(identifying: Bool) -> SystemStepLayout {
        if let root = snapshot.owned { return SystemStepLayout.owned(root, identifying: identifying) }
        guard identifying else { return shape(for: snapshot.members).layout }
        let members = snapshot.members
        return Self.layout(members, Self.wires(for: members), identifying: true)
    }

    /// The system's wires and step numbering in this state. A system without copies has one shape in every state, so
    /// it is built once and kept, not rebuilt on every step.
    struct Shape: Sendable {
        let routes: SystemRoutes<Spec>
        let layout: SystemStepLayout
        var wires: [SystemWire<Spec>] { routes.wires }
    }

    func shape(for members: @autoclosure () -> [SystemMemberState]) -> Shape {
        let key = ObjectIdentifier(Self.self)
        switch fixedSystemShapes.withLock({ $0[key] }) {
        case let kept as Shape:
            return kept
        case is Changing:
            return Self.shape(of: members())
        default:
            let built = Self.shape(of: members())
            let kept: any Sendable = Self.hasFixedShape ? built : Changing()
            fixedSystemShapes.withLock { $0[key] = kept }
            return built
        }
    }

    private static func shape(of members: [SystemMemberState]) -> Shape {
        let routes = SystemRoutes<Spec>(members)
        return Shape(routes: routes, layout: Self.layout(members, routes.wires))
    }

    init(snapshot: SystemSnapshot) {
        self.snapshot = snapshot
    }

    init(members: [SystemMemberState], configuration: SystemConfiguration,
         owner: NetworkOwner, leases: LinkedLeases = LinkedLeases()) {
        let storage = WireStorage(leases: leases, configuration: configuration, child: Spec.mount(members))
        snapshot = SystemSnapshot(Spec.self, owner: owner, transport: storage)
    }

    /// The model's own Configuration.
    public var configuration: Spec.Configuration {
        // `initialMachines(configuration:)` stores a `Spec.Configuration`, and every step keeps it.
        snapshot.configuration.value as! Spec.Configuration // swiftlint:disable:this force_cast
    }

    /// One step of the system: its action, the system after it, and the passed-through requests of the step.
    struct Step {
        let action: Action
        let machine: SystemMachine
        let outputs: [TransitionEffectObservation]
        var inside: Int?
    }

    /// Stop crosses member and handler boundaries, including enumerators whose
    /// continuation is throwing and which would otherwise advance a choice.
    private enum EndOfNetwork: Error {
        case stop
        case observer(any Error)
    }

    enum Visit {
        case all, inputs
        case inside(SystemModels, Shape)
    }

    /// Only a capacity rejection leaves receiver acceptance unresolved.
    enum Front: Sendable { case waiting, noRoom, refused, accepted }

    /// The actor can accept outside actions between its own turns. A linked
    /// runner and a return handler also leave input admission alone. Evaluate
    /// each holding site once, before the point at which it can admit inputs.
    func visitNetwork(for selected: Action?, quiet: Bool = true, supplied: Bool = false,
                      scope: Visit = .all, qualified: Bool = false, services: ServiceCalls? = nil,
                      reception: (Int, Front) -> Void = { _, _ in },
                      inspected: ((Int, Bool) -> Void)? = nil, offerBoundary: (() -> Void)? = nil,
                      _ receive: (MachineOutcome<Self>) throws -> Bool) throws {
        let replay = (qualified || ChoiceScript.current != nil) ? nil : ChoiceScript.selected
        replay?.settlingOutputs()
        // A consumer error must pass through model evaluation untouched.
        func visit(_ event: MachineOutcome<Self>) throws -> Bool {
            if qualified { return try receive(event) }
            if case .step = event { try replay?.verifyRecordedAttempt(settled: true) }
            do { return try receive(event) } catch { throw EndOfNetwork.observer(error) }
        }
        let models: SystemModels, shape: Shape
        let inputOnly: Bool, offer: Bool
        switch scope {
        case .inside(let source, let bound):
            (models, shape) = (source, bound)
            (inputOnly, offer) = (false, false)
        case .inputs, .all:
            models = snapshot.models
            shape = self.shape(for: models.members)
            if case .inputs = scope { inputOnly = true } else { inputOnly = selected.map(Self._isInput) == true }
            offer = selected == nil || inputOnly
        }
        let layout = shape.layout
        let sites = 1..<(layout.count + 1)
        var holdingSites = quiet && (offer || offerBoundary != nil) ? layout.holding[...] : []
        let last = holdingSites.last
        // Pull forward only the receiver turns needed by a queued request.
        // Consume their occurrences here, in order, and skip their later slots.
        var visited: [Int: Bool] = [:]
        let full = selected == nil && replay == nil && !inputOnly
        var busy = false
        func outside() throws {
            guard !busy else { return }
            if let offerBoundary { offerBoundary(); return }
            guard offer else { return }
            if let replay, replay.expectedSite != nil { return }
            try withIDPools {
                try Spec.visitInputs(at: models, selected: selected, supplied: supplied, services: services,
                                     admits: { try admits(demand: Spec._sends($0), on: shape.wires, from: models) }) { action, event in
                    try publish(event, from: models, on: shape.routes, as: action, site: nil,
                                services: services, visit)
                }
            }
        }
        do {
            if full, case .all = scope, quiet, !supplied, services == nil,
               var prior = linkedSource?.take() {
                try prior.consume(inputs: outside, visit: visit)
                return
            }
            if last == nil {
                try outside()
                if inputOnly { return }
            }
            for site in sites {
                if visited[site] != nil { continue }
                if full, site <= shape.wires.count, models.queues[site - 1].count > 0 {
                    let blocked = try layout.dependencies[site]?.contains { turn in
                        if let moved = visited[turn] { return moved }
                        let moved = try visitHoldingTurn(turn, from: models, on: shape, stopOnMove: false,
                                                         inspected: inspected, visit)
                        visited[turn] = moved
                        return moved
                    }
                    if blocked == true {
                        reception(site - 1, .waiting)
                    } else if let result = try delivery(on: site - 1, from: models, routes: shape.routes, visit) {
                        reception(site - 1, result)
                    }
                    continue
                }
                let holding = holdingSites.first == site
                if holding { holdingSites = holdingSites.dropFirst() }
                let requested = !inputOnly && (replay == nil || replay?.expectedSite == site)
                if requested || holding {
                    func take(_ event: MachineOutcome<Self>) throws -> Bool {
                        if holding, case .step(let step) = event, SystemScheduling.isMove(
                            changed: step.successor.snapshot != snapshot, said: !step.outputs.isEmpty) {
                            busy = true
                            if inputOnly { return false }
                        }
                        return try !requested || visit(event)
                    }
                    if requested {
                        try visitInside(site, from: models, on: shape, for: selected, services: services,
                                        inspected: inspected, take)
                    } else {
                        // A quietness probe is not part of the selected input's choice script.
                        try ChoiceScript.$selected.withValue(nil) {
                            try ChoicePicker.$current.withValue(nil) {
                                try visitInside(site, from: models, on: shape, for: nil, take)
                            }
                        }
                        if busy { return }
                    }
                }
                if site == last {
                    try outside()
                    if inputOnly { return }
                }
            }
        } catch EndOfNetwork.stop where !qualified {
            return
        } catch EndOfNetwork.observer(let error) where !qualified {
            throw error
        }
    }

    /// Runs `body` with the check's id pools: a `MemberID` parameter ranges over its pool. A model held by another takes
    /// the pools of the outermost model, which the check bounded.
    func withIDPools<Result>(_ body: () throws -> Result) rethrows -> Result {
        let pools = snapshot.configuration.pools.sizes.isEmpty ? MemberIDPools.current : snapshot.configuration.pools
        return try MemberIDPools.$current.withValue(pools, operation: body)
    }

    /// Static metadata describes the empty start. Each snapshot binds the same declarations to its live ids.
    static var initialLayout: SystemStepLayout {
        layout([], Spec.wires.filter { $0.bind == nil })
    }

    public static var _systemAnswerSteps: Set<Int> { initialLayout.answers }
    public static var _systemInsideStepCount: Int { initialLayout.count }
    public static var _systemLinkedRunners: [Set<Int>] { initialLayout.runners.map(\.steps) }

    static func layout(_ states: [SystemMemberState], _ wires: [SystemWire<Spec>], identifying: Bool = false) -> SystemStepLayout {
        var result = SystemStepLayout(count: wires.count + Spec._ownerTurnCount)
        for (index, wire) in wires.enumerated() {
            if identifying { result.addresses.append(wire.address(index + 1)) }
            if wire.carried == nil { result.answers.insert(index + 1) }
        }
        if identifying {
            for turn in 0..<Spec._ownerTurnCount {
                result.addresses.append(.init(number: wires.count + turn + 1, box: 0, turn: turn + 1))
            }
        }
        for (box, member) in Spec.members.enumerated() {
            let state = states.isEmpty ? nil : states[box]
            let start = result.count
            let instances: [(Int?, (any SystemMemberMachine)?)] = member.isCopies
                ? state?.copies.map { ($0.number, $0.machine) } ?? [] : [(nil, state?.base)]
            for (number, instance) in instances {
                let key = [box] + (number.map { [$0] } ?? [])
                let nested = (instance as? any ScheduledSystem)?.schedulingLayout(identifying: identifying)
                let count = nested?.count ?? member.insideStepCount
                let offset = result.count
                if identifying {
                    for site in 0..<count {
                        let inner = nested?.addresses[site]
                        let address = _OwnedTurn(number: offset + site + 1, box: box + 1, turn: site + 1,
                                                 copy: number, inner: inner.map { [$0] } ?? [])
                        result.addresses.append(nested != nil && inner == nil ? nil : address)
                    }
                }
                let runners = nested?.runners ?? member.linkedRunners.enumerated().map { ([$0.offset], $0.element) }
                let children = runners.map { (key + $0.key, Set($0.steps.map { offset + $0 })) }
                if member.isLinked {
                    var own = Set((offset + 1)..<(offset + count + 1)).subtracting(children.flatMap { $0.1 })
                    for (index, wire) in wires.enumerated()
                        where wire.linkedMember == box && wire.carried != nil && wire.copyNumber == number {
                        own.insert(index + 1)
                        if let nested, !nested.holding.isEmpty {
                            result.dependencies[index + 1] = nested.holding.map { offset + $0 }
                        }
                    }
                    result.runners.append((key, own))
                }
                if !member.isLinked {
                    result.holding.append(contentsOf: (offset + 1)..<(offset + count + 1))
                }
                result.runners += children
                result.answers.formUnion((nested?.answers ?? member.answerSteps).map { offset + $0 })
                result.count += count
            }
            result.memberCounts.append(result.count - start)
        }
        result.exempt = result.answers.union(result.runners.flatMap(\.steps))
        let exempt = result.exempt
        result.holding.removeAll { exempt.contains($0) }
        return result
    }

    static func wires(for members: [SystemMemberState], binding: (Int, SystemWire<Spec>) -> Void = { _, _ in })
        -> [SystemWire<Spec>] {
        // A declaration has at most one inbox and one outbox. Both expand
        // over the same ordered live copies, even when other roles intervene.
        var first: [Int: Int] = [:]
        var wires: [SystemWire<Spec>] = []
        for (index, template) in Spec.wires.enumerated() {
            let role = template.linkedMember
            let start = wires.count
            let other = first.updateValue(start, forKey: role)
            if let bind = template.bind {
                for copy in members[role].copies { wires.append(bind(copy.number)) }
            } else {
                wires.append(template)
            }
            for slot in start..<wires.count {
                wires[slot].declaration = index
                if let other {
                    let paired = other + (slot - start)
                    wires[slot].counterpart = paired
                    wires[paired].counterpart = slot
                }
                binding(slot, wires[slot])
            }
        }
        return wires
    }

    func restoring(_ owner: NetworkOwner, members: [SystemMemberState], from before: [SystemMemberState]) throws -> Self {
        var parts = members
        // Only a new recipient needs the expanded roster. All fresh copies
        // installed by this restoration share the same binding.
        lazy var routes = SystemRoutes<Spec>(members)
        for (box, role) in Spec.members.enumerated() where role.isLinked {
            try parts[box].installDrivers(at: box, from: before[box], on: routes)
        }
        let candidate = SystemModels(members: parts, configuration: snapshot.configuration, owner: owner)
        return try Self(members: parts, configuration: snapshot.configuration, owner: NetworkOwner(Spec.load(candidate)),
                        leases: snapshot.leases)
    }

    /// The site is resolved before execution, even when two boxes lift to the same action.
    func visitInside(_ number: Int, from models: SystemModels, on shape: Shape, for selected: Action?, services: ServiceCalls? = nil,
                     inspected: ((Int, Bool) -> Void)? = nil, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        let wires = shape.wires
        guard number > wires.count else {
            let wire = wires[number - 1]
            guard selected == nil || selected == wire.delivery else { return }
            if models.queues[number - 1].count > 0, try waiting(number - 1, from: models, on: shape) { return }
            _ = try delivery(on: number - 1, from: models, routes: shape.routes, services: services, visit)
            return
        }
        var rest = number - wires.count
        if rest <= Spec._ownerTurnCount {
            try Spec.visitOwnerTurns(_systemModelForStep(), at: rest) { turn, action in
                guard selected == nil || selected == action else { return }
                guard try admits(demand: Spec._sends(action), on: wires, from: models) else {
                    if try !visit(.capacityRejected(action)) { throw EndOfNetwork.stop }
                    return
                }
                try evaluating(action) {
                    try Spec.visitOwn(models, services: services, {
                        try Spec.takeOwnerTurn(turn, on: &$0, services: services)
                    }) {
                        try publish($0, from: models, on: shape.routes, as: action, site: number,
                                services: services, visit)
                    }
                }
            }
            return
        }
        rest -= Spec._ownerTurnCount
        let counts = shape.layout.memberCounts
        for (box, member) in Spec.members.enumerated() {
            if rest > counts[box] { rest -= counts[box]; continue }
            let position = try memberSite(box: box, offset: rest, in: models.members)
            // A carried send can leave through a supplied door or an owned
            // output handler. Its owner has already resolved shared destinations.
            let publishing = member.isLinked ? shape.routes.outbox(for: box, copy: position.copy) : nil
            // An owned turn's output can call a sibling even when this owner has no wires of its own.
            if !member.isLinked || publishing != nil || shape.routes.hasBindings(for: box) {
                guard let site = try position.address(number, box: box),
                      try admits(demand: Spec._sends(site), on: wires, from: models, publishing: publishing) else { return }
            }
            var successful = false
            try member.inside(models.members[box], box, rest, selected, services) { action, event in
                if case .step = event { successful = true }
                try publish(event, from: models, on: shape.routes, as: action, site: number,
                            services: services, visit)
            }
            inspected?(box, successful)
            return
        }
    }

    private func evaluating(_ action: Action, _ body: () throws -> Void) throws {
        do { try body() } catch let reason as NativeMachineEvaluationError where reason.isModelEvaluationFailure {
            throw MachineActionEvaluationFailure(action: action, reason: reason)
        }
    }

    private func visitHoldingTurn(_ site: Int, from models: SystemModels, on shape: Shape, stopOnMove: Bool,
                                  inspected: ((Int, Bool) -> Void)? = nil, _ visit: (MachineOutcome<Self>) throws -> Bool) throws -> Bool {
        var moved = false
        do {
            try visitInside(site, from: models, on: shape, for: nil, inspected: inspected) { event in
                if !moved, case .step(let step) = event {
                    moved = SystemScheduling.isMove(changed: step.successor.snapshot != snapshot, said: !step.outputs.isEmpty)
                }
                if moved && stopOnMove { return false }
                return try visit(event)
            }
        } catch EndOfNetwork.stop where stopOnMove && moved {}
        return moved
    }

    /// For a single delivery, stop at the first blocker without consuming
    /// the request's choice script or the actor's random draw.
    private func waiting(_ index: Int, from models: SystemModels, on shape: Shape) throws -> Bool {
        guard let turns = shape.layout.dependencies[index + 1] else { return false }
        return try ChoiceScript.$selected.withValue(nil) {
            try ChoicePicker.$current.withValue(nil) {
                try turns.contains { turn in
                    try visitHoldingTurn(turn, from: models, on: shape, stopOnMove: true) { _ in true }
                }
            }
        }
    }

    /// Reserve against the pre-state. All branches of an operation share the same
    /// bound, including a handler that happens to say nothing on this occurrence.
    @_documentation(visibility: internal)
    public func _systemModelForDelivery(_ action: Action) throws -> Spec.Model? {
        guard snapshot.owned == nil else { return try _systemModelForStep() }
        let models = snapshot.models
        let wires = shape(for: models.members).wires
        guard try admits(demand: Spec._sends(action), on: wires, from: models) else { return nil }
        return try Self.modelForStep(at: snapshot)
    }

    func admits(demand: LinkSlots, on wires: [SystemWire<Spec>], from models: SystemModels, publishing: Int? = nil) throws -> Bool {
        if demand.sendsNothing { return true }
        // A missing plan cannot justify suppressing an occurrence, even if a
        // different port would refuse for lack of room.
        guard demand.counted else { throw SystemMachineError.exceededQueueBound }
        for destination in demand.nested {
            var members = models.members
            for box in destination.path.dropLast() {
                guard members.indices.contains(box), let child = members[box].base?.snapshot as? SystemSnapshot else {
                    throw SystemMachineError.memberMismatch
                }
                members = child.members
            }
            guard let box = destination.path.last, members.indices.contains(box),
                  let queue = members[box].driver?.queues.inbox else { throw SystemMachineError.memberMismatch }
            guard queue.hasRoom(for: destination.count) else {
                RefusalReasons.note("A wire this step can send on is full")
                return false
            }
        }
        let queues = models.queues
        for (index, wire) in wires.enumerated() {
            guard let port = index == publishing ? wire.outputPort : wire.port else { continue }
            let count = demand[port]
            guard queues[index].hasRoom(for: count) else {
                RefusalReasons.note("A wire this step can send on is full")
                return false
            }
        }
        return true
    }

    private func delivery(on index: Int, from models: SystemModels, routes: SystemRoutes<Spec>, services: ServiceCalls? = nil,
                          _ visit: (MachineOutcome<Self>) throws -> Bool) throws -> Front? {
        let wires = routes.wires
        let wire = wires[index]
        guard try visit(.attempt(wire.delivery)) else { throw EndOfNetwork.stop }
        let queue = models.queues[index]
        guard queue.count > 0 else { return nil }
        let other = wire.counterpart
        let target = wire.carried == nil ? nil : other
        // Driver can reserve the raw batch when every event is retained.
        // A filtering handler instead needs its checked, post-filter row.
        let filtered = target.flatMap { wires[$0].dropped.isEmpty ? nil : $0 }
        let site = _OwnedTurn(number: index + 1, box: -1, turn: wire.declaration + 1)
        guard try admits(demand: Spec._sends(site), on: wires, from: models, publishing: filtered) else {
            if try !visit(.capacityRejected(wire.delivery)) { throw EndOfNetwork.stop }
            return .noRoom
        }
        var front = Front.refused
        try evaluating(wire.delivery) {
            let demand = ReceiverDemand.delivery(dropping: target.map { wires[$0].dropped })
            try wire.visitReceiver(models, demand: demand, services: services) { event in
                if case .attempt = event { return }
                if case .capacityRejected = event, front != .accepted { front = .noRoom }
                if case .step = event { front = .accepted }
                try publish(event, from: models, on: routes, as: wire.delivery, site: index + 1,
                            outbox: target, services: services, visit)
            }
        }
        return front
    }

    private func publish(_ event: SystemBoxEvent, from models: SystemModels, on routes: SystemRoutes<Spec>,
                         as action: Action,
                         site: Int?, outbox: Int? = nil, services: ServiceCalls?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        func yield(_ event: MachineOutcome<Self>) throws {
            if try !visit(event) { throw EndOfNetwork.stop }
        }
        switch event {
        case .attempt: try yield(.attempt(action))
        case .capacityRejected: try yield(.capacityRejected(action))
        case .step(let step, let branch, let taken, let nested):
            try evaluating(action) {
                let wires = routes.wires
                let leases = step.acknowledged ?? snapshot.leases
                let delivered = try step.driver.map { driver -> (SystemWire<Spec>, any PhysicalDriver) in
                    guard let site, wires.indices.contains(site - 1) else { throw SystemMachineError.memberMismatch }
                    return (wires[site - 1], driver)
                }
                try sending(step, from: models, on: routes, delivered: delivered, leases: leases, services: services) { routed, consumed in
                    guard let routed else { return try yield(.capacityRejected(action)) }
                    // Network projections include explicit silent turns. Only movement
                    // after routing occupies the holder for input admission.
                    var result = MachineStep<Self>(action: action, successor: routed.member, inside: site,
                                                   outputs: routed.outputs, reply: step.reply, branch: branch)
                    if _TakenOutputs.recording {
                        var posts = routed.posts
                        if let outbox, !step.published.isEmpty {
                            let members = Spec.members
                            posts += step.published.map { wires[outbox].publication($0, in: members) }
                        }
                        result.receipt = TurnReceipt(taken: consumed.isEmpty ? taken : taken + consumed, nested: nested,
                                                     inside: site, outputs: routed.outputs, posts: posts, reply: step.reply)
                    }
                    try yield(.step(result))
                }
            }
        }
    }

    typealias Routed = (member: Self, outputs: [TransitionEffectObservation], posts: [_WirePost])

    /// Settle each handler binding and admit its complete batch before asking for the next binding.
    func sending(_ step: SystemBoxStep, from models: SystemModels, on routes: SystemRoutes<Spec>,
                 delivered: (SystemWire<Spec>, any PhysicalDriver)? = nil, leases: LinkedLeases,
                 services: ServiceCalls? = nil,
                 _ visit: (Routed?, [HandlerInvocation]) throws -> Void) throws {
        try Spec.settle(step, from: models, services: services) { event in
            switch event {
            case .attempt: break
            case .capacityRejected: try visit(nil, [])
            case .step(let settled, _, let taken, _):
                try visit(routing(settled, from: models, on: routes, delivered: delivered, leases: leases), taken)
            }
        }
    }

    /// The child operation and its handlers have already finished. Only
    /// apply the recorded sends at the enclosing recipient.
    func posting(_ requests: [_AuthoredRequest]) throws
        -> (member: any SystemMemberMachine, outputs: [TransitionEffectObservation], posts: [_WirePost]) {
        let models = snapshot.installed
        let box = Spec.members.count
        let step = SystemBoxStep(members: [], requests: requests.map { SystemBoxRequest(box: box, made: $0) })
        let result = try routing(step, from: models, on: shape(for: models.members).routes, delivered: nil, leases: snapshot.leases)
        return (result.member, result.outputs, result.posts)
    }

    /// Nested and top-level turns commit the same complete batch or roll it back.
    private func routing(_ settled: SystemBoxStep, from models: SystemModels, on original: SystemRoutes<Spec>,
                         delivered: (SystemWire<Spec>, any PhysicalDriver)?, leases: LinkedLeases) throws -> Routed {
        var members = models.members
        for box in settled.members { members[box.box] = box.member }
        var routes = original
        if !Self.hasFixedShape { routes.bind(members) }
        // An output handler may retire its sender as part of this same turn.
        if let (wire, driver) = delivered, Self.hasFixedShape || routes.receiver(for: wire.linkedMember, copy: wire.copyNumber) != nil {
            try members[wire.linkedMember].updateDriver(for: wire.copyNumber) { _, _ in driver }
        }
        for change in settled.members where Spec.members[change.box].isLinked {
            let box = change.box
            try members[box].installDrivers(at: box, from: models.members[box], on: routes)
        }
        var leases = leases
        var routed = try Spec.route(settled.requests, into: &members, routes: routes, leases: &leases)
        if !Self.hasFixedShape {
            Spec.retireOwnedCopies(from: models.members, to: members, leases: &leases, outputs: &routed.outputs)
        }
        let candidate = SystemModels(members: members, configuration: snapshot.configuration, owner: settled.owner ?? snapshot.owner)
        let owner = try NetworkOwner(Spec.load(candidate))
        let next = Self(members: members, configuration: snapshot.configuration, owner: owner, leases: leases)
        return (next, routed.outputs, routed.posts)
    }

    // MARK: Running

    // A running system is a `LiveMachine` (Runtime/LiveMachine.swift): `send` takes an outside input, then the inside
    // steps `SystemScheduling` picks until none can run, through `_liveInputOutcomes` and `_liveInsideOutcomes` below.

    /// Whether the system is idle, as the model decides it: no message waits on any of its wires, no inside step is
    /// enabled, and every member is idle, so no message waits at any depth inside it.
    public var isIdle: Bool {
        get throws {
            if let root = snapshot.owned {
                return try observeOwned(root, exhaustive: true, reuse: collectedTurns).isIdle
            }
            let models = snapshot.models
            return try idle(models, on: shape(for: models.members))
        }
    }

    func idle(_ models: SystemModels, on shape: Shape, exhaustive: Bool = true,
              reception: (Int, Front) -> Void = { _, _ in }) throws -> Bool {
        let lengths = models.queues.map(\.count)
        // A live read needs only one witness. In particular it must never deliver
        // a queued request to determine whether that same queue is empty.
        if !exhaustive, !SystemScheduling.isIdle(length: lengths, enabled: [], membersIdle: true) { return false }
        let source = exhaustive ? linkedSource : nil
        if let prior = source?.demand.withLock({ $0 }), prior.recording == _TakenOutputs.recording {
            for (index, front) in prior.fronts { reception(index, front) }
            return prior.idle
        }
        var demand = source.map { _ in LinkedSource<Spec>.Demand() }
        var seen = Array(repeating: 0, count: models.members.count)
        var ready = Set<Int>()
        var enabled: [Int] = []
        do {
            try visitNetwork(for: nil, scope: .inside(models, shape), qualified: true, reception: { index, front in
                demand?.fronts.append((index, front))
                reception(index, front)
            }, inspected: { box, successful in
                seen[box] += 1
                if successful { ready.insert(box) }
            }, offerBoundary: source.map { _ in { demand?.entries.append(.inputs) } }) { event in
                demand?.record(event)
                if case .step(let step) = event, let site = step.inside, enabled.last != site {
                    enabled.append(site)
                    return exhaustive
                }
                return true
            }
        } catch EndOfNetwork.stop where !exhaustive && !enabled.isEmpty {
            return false
        }
        let members = Spec.members
        let membersIdle = try members.indices.allSatisfy { box in
            let state = models.members[box]
            // A whole scalar member with no network answered every raw site
            // above, including silent successes. Local queues and sites skipped
            // by the holder's admission policy have distinct idle obligations.
            if let child = state.base, seen[box] == shape.layout.memberCounts[box],
               child is any ModelDefinition || (child.snapshot as? SystemSnapshot)?.owned != nil {
                return !ready.contains(box)
            }
            return try members[box].idle(state)
        }
        let idle = SystemScheduling.isIdle(length: lengths, enabled: enabled, membersIdle: membersIdle)
        demand?.idle = idle
        if let source, let complete = demand { source.demand.withLock { $0 = complete } }
        return idle
    }

    /// Whether the receiver of some wire refuses the message at the front of its queue, as the model decides it: the
    /// built-in claim `NoUnacceptedMessage` fails. A delivery held back by the capacity rule is not a refusal.
    func refusesAFront(from models: SystemModels, on shape: Shape, checked: [Int: Front] = [:]) throws -> Bool {
        try shape.wires.indices.contains { index in
            let queue = models.queues[index]
            guard queue.count > 0 else { return false }
            switch checked[index] {
            case .waiting, .accepted: return false
            case .refused: return true
            case .noRoom: break
            case nil: if try waiting(index, from: models, on: shape) { return false }
            }
            let accepted: Bool
            do {
                try shape.wires[index].visitReceiver(models, demand: .acceptance) { _ in }
                accepted = false
            } catch ReceiverDemand.Accepted.front {
                accepted = true
            }
            return SystemScheduling.isUnaccepted(queued: queue.count, accepted: accepted)
        }
    }
}

/// A system as an application runs it. Its outputs are the requests that leave it: its own effects that no wire carries
/// and its members' passed-through effects, as the generated `Output` enum. A handler gets the author's struct.
extension SystemMachine: LiveMachine {
    public typealias Output = Spec.Output

    public static var _liveLinkedRunners: [Set<Int>] { _systemLinkedRunners }

    /// Only an action a passed-through input names is sent from outside; a member's turn is a step inside.
    public static func _isInput(_ action: Action) -> Bool { (try? _systemFormalCall(for: action)) != nil }

    public static func _notAnInput(_: Action) -> any Error { LinkedDoorError.cannotSend(String(describing: Spec.Model.self)) }

    public func _liveInputOutcomes(_ action: Action, services: ServiceCalls? = nil) throws
        -> [(machine: Self, requests: [TransitionEffectObservation])] {
        try turnOutcomes(action, inputOnly: true, services: services)
    }

    /// Replay may select a scheduled turn by its action. Applications can only send a declared input.
    ///
    /// A live pick ranges over legal outcomes in the same order as checking.
    /// A choice made before the receiver guards could select a refused binding.
    func turnOutcomes(_ action: Action, inputOnly: Bool, quiet: Bool = true, services: ServiceCalls? = nil) throws
        -> [(machine: Self, requests: [TransitionEffectObservation])] {
        try withoutPicking { try allTurnOutcomes(action, inputOnly: inputOnly, quiet: quiet, services: services) }
    }

    private func allTurnOutcomes(_ action: Action, inputOnly: Bool, quiet: Bool, services: ServiceCalls?) throws
        -> [(machine: Self, requests: [TransitionEffectObservation])] {
        var result: [(machine: Self, requests: [TransitionEffectObservation])] = []
        try visitLive(action, inputOnly: inputOnly, quiet: quiet, services: services) { step in
            result.append((step.successor, step.outputs))
            return true
        }
        return result
    }

    func visitLive(_ action: Action, inputOnly: Bool, quiet: Bool, services: ServiceCalls? = nil,
                   _ accept: (MachineStep<Self>) throws -> Bool) throws {
        func visit(_ event: MachineOutcome<Self>) throws -> Bool {
            guard case .step(let step) = event, step.visible else { return true }
            return try accept(step)
        }
        do {
            if let root = snapshot.owned {
                guard !inputOnly || Self._isInput(action) else { throw Self._notAnInput(action) }
                try visitOwned(root, selected: action, quiet: quiet, supplied: true, services: services, visit)
            } else {
                let external = Self._isInput(action)
                guard !inputOnly || external else { throw Self._notAnInput(action) }
                try visitNetwork(for: action, quiet: quiet, supplied: external, scope: inputOnly ? .inputs : .all, services: services, visit)
            }
        } catch let failure as MachineActionEvaluationFailure<Action> { throw failure.reason }
    }

    /// Whether this input would be possible if the model were quiet.
    public func _liveInputWaitsForQuiet(_ action: Action) throws -> Bool {
        var possible = false
        try withoutPicking {
            try visitLive(action, inputOnly: true, quiet: false) { _ in
                possible = true
                return false
            }
        }
        return possible
    }

    /// Every outcome, as `turnOutcomes` works them out; the run picks among them.
    public func _liveInsideOutcomes(_ number: Int, services: ServiceCalls? = nil) throws -> [(machine: Self, requests: [TransitionEffectObservation])] {
        try withoutPicking {
            var result: [(machine: Self, requests: [TransitionEffectObservation])] = []
            do {
                try visitSite(number, for: nil, services: services) { event in
                    if case .step(let move) = event, move.visible { result.append((move.successor, move.outputs)) }
                    return true
                }
            } catch let failure as MachineActionEvaluationFailure<Action> { throw failure.reason }
            return result
        }
    }

    public static func _liveOutput(_ request: TransitionEffectObservation) throws -> Spec.Output {
        try Spec.output(request)
    }

    public var _liveState: Spec.Model {
        get throws { try Self.model(at: snapshot, exhaustive: false) }
    }
}

struct SystemStepLayout: Sendable {
    var count: Int
    var memberCounts: [Int] = []
    var runners: [(key: [Int], steps: Set<Int>)] = []
    var answers: Set<Int> = []
    var exempt: Set<Int> = []
    var holding: [Int] = []
    var dependencies: [Int: [Int]] = [:]

    /// Only requested for a changing roster with a strong promise.
    var addresses: [_OwnedTurn?] = []

    static func owned<Root: _LinkedComposable>(_ root: Root, identifying: Bool) -> Self {
        var holding: [Int] = []
        var addresses: [_OwnedTurn?] = []
        let count = root._turnSites { turn in
            guard let site = turn as? _OwnedTurn else { return }
            if identifying { site.record(in: &addresses) }
            if Root._holdsActions(turn), holding.last != site.number {
                holding.append(site.number)
            }
        }
        if identifying { while addresses.count < count { addresses.append(nil) } }
        return Self(count: count, holding: holding, addresses: addresses)
    }
}

protocol ScheduledSystem: LiveMachine {
    func _liveInputOutcomes(_ action: Action, services: ServiceCalls?) throws -> [(machine: Self, requests: [TransitionEffectObservation])]
    func _liveInputWaitsForQuiet(_ action: Action) throws -> Bool
    func _liveInsideOutcomes(_ number: Int, services: ServiceCalls?) throws -> [(machine: Self, requests: [TransitionEffectObservation])]
    init(snapshot: SystemSnapshot)
    func routingSite(_ site: Int) throws -> _OwnedTurn?
    func schedulingLayout(identifying: Bool) -> SystemStepLayout
    func projection(of snapshot: SystemSnapshot, layout: SystemProjection) throws -> TLAStateProjection
    var layout: SystemStepLayout { get }
    /// Whether the system's wires and step numbering are the same in every state.
    static var hasFixedShape: Bool { get }
    /// Whether the system has an input: an action of its own or of a member that it passes through.
    static var declaresInput: Bool { get }
}

extension SystemMachine {
    static var hasFixedShape: Bool { Spec.members.allSatisfy(\.hasFixedShape) }
}

/// By system type: the shape of a system whose shape never changes, or `Changing` for a system with copies.
private let fixedSystemShapes = Locked<[ObjectIdentifier: any Sendable]>([:])

/// Marks a system type whose shape changes with its copies, so it is built in each state.
private struct Changing: Sendable {}

extension SystemMachine: ScheduledSystem {
    static var declaresInput: Bool { !Spec._ownerInputs.isEmpty || Spec.passthroughs.contains { $0.input != nil } }
}

private extension SystemWire {
    func address(_ site: Int) -> _OwnedTurn {
        _OwnedTurn(number: site, box: -1, turn: declaration + 1, copy: copyNumber)
    }
}

/// A live copy selects the actual value at its physical site. The checked
/// bound depends on the role and declared site, independently of copy order.
private struct MemberSite {
    let machine: any SystemMemberMachine
    let copy: Int?
    let turn: Int

    func address(_ number: Int, box: Int) throws -> _OwnedTurn? {
        var inner: [_OwnedTurn] = []
        if let system = machine as? any ScheduledSystem {
            guard let nested = try system.routingSite(turn) else { return nil }
            inner = [nested]
        }
        return _OwnedTurn(number: number, box: box + 1, turn: turn, copy: copy, inner: inner)
    }
}

extension SystemMachine {
    private func memberSite(box: Int, offset: Int, in parts: [SystemMemberState]) throws -> MemberSite {
        let member = Spec.members[box], state = parts[box]
        if member.isCopies {
            let width = member.insideStepCount
            guard width > 0, state.copies.indices.contains((offset - 1) / width) else { throw SystemMachineError.memberMismatch }
            let copy = state.copies[(offset - 1) / width]
            return MemberSite(machine: copy.machine, copy: copy.number, turn: (offset - 1) % width + 1)
        }
        guard let instance = state.base else { throw SystemMachineError.memberMismatch }
        return MemberSite(machine: instance, copy: nil, turn: offset)
    }

    func routingSite(_ site: Int) throws -> _OwnedTurn? {
        guard site > 0 else { throw SystemMachineError.memberMismatch }
        if let root = snapshot.owned {
            var selected: _OwnedTurn?
            _ = root._turnSites { turn in
                if let owned = turn as? _OwnedTurn, owned.number == site { selected = owned }
            }
            return selected
        }
        let parts = snapshot.members
        let shape = shape(for: parts)
        let wires = shape.wires
        if site <= wires.count { return wires[site - 1].address(site) }
        var rest = site - wires.count
        if rest <= Spec._ownerTurnCount { return .init(number: site, box: 0, turn: rest) }
        rest -= Spec._ownerTurnCount
        for (box, width) in shape.layout.memberCounts.enumerated() {
            if rest > width { rest -= width; continue }
            return try memberSite(box: box, offset: rest, in: parts).address(site, box: box)
        }
        throw SystemMachineError.memberMismatch
    }
}
