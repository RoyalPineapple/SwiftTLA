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

/// Only application values with installed links carry transport. Value copies
/// share this immutable metadata until a send produces the next installation.
@_documentation(visibility: internal)
public final class _InstalledTransport: Sendable {
    let wires: WireStorage
    init(_ wires: WireStorage) { self.wires = wires }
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
        let wires = SystemSnapshot<Self>.wires(for: parts)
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
public struct SystemSnapshot<Spec: SystemSpecification>: StateMachine, Hashable {
    public var snapshot: Self { self }
    private(set) var owner: NetworkOwner
    private(set) var transport: WireStorage

    /// The app keeps the installed wire metadata alongside its actual root. The
    /// checker already owns it separately, so roots in its graph never carry it.
    fileprivate var applicationValue: Spec.Model {
        guard let value = owner.value as? Spec.Model else {
            preconditionFailure("An installed system must retain its declared root")
        }
        return attachingTransport(to: value)
    }

    private func attachingTransport(to root: Spec.Model) -> Spec.Model {
        guard let field = Spec._transport else { return root }
        var value = root
        value[keyPath: field] = _InstalledTransport(transport)
        return value
    }

    fileprivate static func installedValue(_ root: Spec.Model) throws -> Self {
        var value = root
        guard let field = Spec._transport, let installed = value[keyPath: field] else {
            // A plain Swift initializer supplies a complete value. Install its
            // endpoints without selecting a different starting value.
            return try _ownedProjection(value, binding: .root)
        }
        value[keyPath: field] = nil
        return Self(owner: NetworkOwner(value), transport: installed.wires)
    }

    /// A declared network can have no wires in a particular state, e.g.
    /// an empty family. Only entirely owned trees use the direct turn path.
    var owned: (any _LinkedComposable)? {
        guard !Spec._hasLinkedMembers else { return nil }
        guard let model = owner.value as? any _LinkedComposable else {
            preconditionFailure("An owned start must supply a model with turns")
        }
        return model
    }

    func observe(_ root: any _LinkedComposable, inspected: [Int: Bool], reading query: _AuthoredCursor.Query) throws -> _OwnedReadiness {
        try observeOwned(root, exhaustive: true, reuse: turns(for: query.binding), inspectedSites: inspected)
    }

    var installed: SystemModels {
        SystemModels(members: members, configuration: settings, owner: owner, leases: leases)
    }

    var models: SystemModels {
        var models = installed
        models.queues = Spec.queues(models.members)
        return models
    }

    var members: [SystemMemberState] {
        do {
            return try Spec.installed(owner, transport)
        } catch {
            preconditionFailure("An installed root must project its declared members: \(error)")
        }
    }

    mutating func install(_ parts: [SystemMemberState]) throws {
        guard Spec._hasLinkedMembers else { throw ModelCompositionError.missingBinding(Spec.Model.self, "linked installation") }
        owner = try Spec.updatedOwner(owner, parts, settings, queues: physicalQueues)
        transport.child = Spec.mount(parts)
    }

    init(owner: NetworkOwner, transport: WireStorage) {
        self.owner = owner
        self.transport = transport
    }

    var physicalQueues: [any WireMailbox] { Spec.queues(members) }

    /// The enclosing roster reached every site, including synchronous
    /// output handling. Only the nested queues can still prevent idleness.
    var afterObservedTurns: Bool {
        guard Spec._hasLinkedMembers else { return true }
        let parts = members
        if !SystemScheduling.isIdle(length: Spec.queues(parts).map(\.count), enabled: [], membersIdle: true) {
            return false
        }
        for state in parts {
            for member in state.machines {
                guard let child = member as? any ScheduledSystem else { continue }
                if !child.afterObservedTurns { return false }
            }
        }
        return true
    }
    var leases: LinkedLeases { transport.leases }
    var settings: SystemConfiguration { transport.configuration }

    // Local ticket allocation order must not create new graph states.
    // Hash and compare in place. Only diagnostics materialize whole queues.
    private func labels(_ parts: [SystemMemberState]) -> [WireLabels] {
        guard Spec._hasLinkedMembers else { return [] }
        return Spec.labels(parts, transport)
    }

    var queues: [Mailbox<TransitionEffectObservation>] {
        guard Spec._hasLinkedMembers else { return [] }
        return queues(for: members)
    }

    func queues(for members: [SystemMemberState]) -> [Mailbox<TransitionEffectObservation>] {
        labels(members).map { Mailbox(capacity: $0.capacity, pending: Array($0.pending)) }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        let linked = Spec._hasLinkedMembers
        guard lhs.owner == rhs.owner else { return false }
        if !linked { return true }
        let left = lhs.members, right = rhs.members
        guard Spec.linkedParts(left).elementsEqual(Spec.linkedParts(right)) else { return false }
        return lhs.labels(left).elementsEqual(rhs.labels(right)) {
            $0.capacity == $1.capacity && $0.pending.elementsEqual($1.pending)
        }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(owner)
        if Spec._hasLinkedMembers {
            let parts = members
            for part in Spec.linkedParts(parts) { hasher.combine(part) }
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

extension SystemSnapshot {
    public typealias Action = Spec.Action
    public typealias Property = Spec.Property

    /// For each wire, the number of messages its queue holds: its `capacity:`, or 1.
    public static var capacities: [Int] { Spec.wires.map(\.capacity) }

    var wires: [SystemWire<Spec>] { self.owned == nil ? shape(for: self.members).wires : [] }
    var layout: SystemStepLayout { schedulingLayout(identifying: false) }

    func schedulingLayout(identifying: Bool) -> SystemStepLayout {
        if let root = self.owned { return SystemStepLayout.owned(root, identifying: identifying) }
        guard identifying else { return shape(for: self.members).layout }
        let members = self.members
        return Self.layout(members, Self.wires(for: members), identifying: true)
    }

    /// The system's wires and step numbering in this state. A system without copies has one shape in every state, so
    /// it is built once and kept, not rebuilt on every step.
    struct Shape: Sendable {
        let routes: SystemRoutes<Spec>
        let layout: SystemStepLayout
        var wires: [SystemWire<Spec>] { routes.wires }
    }

    func shape(for members: @autoclosure () -> [SystemMemberState], identifying: Bool = false) -> Shape {
        if identifying { return Self.shape(of: members(), identifying: true) }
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

    private static func shape(of members: [SystemMemberState], identifying: Bool = false) -> Shape {
        let routes = SystemRoutes<Spec>(members)
        return Shape(routes: routes, layout: Self.layout(members, routes.wires, identifying: identifying))
    }

    init(members: [SystemMemberState], configuration: SystemConfiguration,
         owner: NetworkOwner, leases: LinkedLeases = LinkedLeases()) {
        let storage = WireStorage(leases: leases, configuration: configuration, child: Spec.mount(members))
        self.init(owner: owner, transport: storage)
    }

    /// Bind the owner to the installed drivers after a start, restoration or turn.
    init(loading parts: SystemModels) throws {
        self.init(members: parts.members, configuration: parts.configuration,
                  owner: try NetworkOwner(Spec.load(parts)), leases: parts.leases)
    }

    /// The model's own Configuration.
    public var configuration: Spec.Configuration {
        // `initialMachines(configuration:)` stores a `Spec.Configuration`, and every step keeps it.
        settings.value as! Spec.Configuration // swiftlint:disable:this force_cast
    }

    /// Only a capacity rejection leaves receiver acceptance unresolved.
    enum Front: Sendable { case noRoom, refused, accepted }

    /// Static metadata describes the empty start. Each snapshot binds the same declarations to its live ids.
    static var initialLayout: SystemStepLayout {
        layout([], Spec.wires.filter { $0.bind == nil })
    }

    public static var _systemAnswerSteps: Set<Int> { initialLayout.answers }
    public static var _systemInsideStepCount: Int { initialLayout.count }
    public static var _systemLinkedRunners: [Set<Int>] { initialLayout.runners }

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
                let runners = nested?.runners ?? member.linkedRunners
                let children = runners.map { group in Set(group.map { offset + $0 }) }
                if member.isLinked {
                    var own = Set((offset + 1)..<(offset + count + 1)).subtracting(children.joined())
                    for (index, wire) in wires.enumerated()
                        where wire.linkedMember == box && wire.carried != nil && wire.copyNumber == number {
                        own.insert(index + 1)
                    }
                    result.runners.append(own)
                }
                result.runners += children
                result.answers.formUnion((nested?.answers ?? member.answerSteps).map { offset + $0 })
                result.count += count
            }
            result.memberCounts.append(result.count - start)
        }
        result.exempt = result.answers.union(result.runners.joined())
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

    /// One installation per recipient, even when both directions are present.
    /// At a start there is no previous roster. Restoration keeps existing FIFOs.
    static func installingDrivers(in members: [SystemMemberState], from before: [SystemMemberState]?) throws -> [SystemMemberState] {
        var parts = members
        lazy var routes = SystemRoutes<Spec>(members)
        for (box, role) in Spec.members.enumerated() where role.isLinked {
            try parts[box].installDrivers(at: box, from: before?[box], on: routes)
        }
        return parts
    }

    func restoring(_ owner: NetworkOwner, members: [SystemMemberState], from before: [SystemMemberState]) throws -> Self {
        let parts = try Self.installingDrivers(in: members, from: before)
        return try Self(loading: SystemModels(members: parts, configuration: settings, owner: owner,
                                             leases: self.leases))
    }

    /// The site is resolved before execution, even when two boxes lift to the same action.
    func visitInside(_ number: Int, from models: SystemModels, on shape: Shape, for selected: Action?, room: () throws -> Bool,
                     resuming cursor: _AuthoredCursor?, services: ServiceCalls? = nil,
                     fronts: LinkedSource<Spec>? = nil, inspected: ((WireStorage.Role, Int, Bool) -> Void)? = nil,
                     reception: (Int, Front) -> Void = { _, _ in },
                     _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        let wires = shape.wires
        guard number > wires.count else {
            let wire = wires[number - 1]
            guard selected == nil || selected == wire.delivery else { return }
            if let front = try delivery(on: number - 1, from: models, routes: shape.routes, room: room,
                                        resuming: cursor, services: services, fronts: fronts, visit) {
                reception(number - 1, front)
            }
            return
        }
        var rest = number - wires.count
        if rest <= Spec._ownerTurnCount {
            let model = try _systemModelForStep()
            try Spec.visitOwnerTurns(model, at: rest, for: selected, picking: cursor?.picker) { turn, action in
                guard try room(), try admits(demand: Spec._sends(action), on: wires, from: models) else {
                    guard let owner = model as? any _LinkedComposable else {
                        throw ModelCompositionError.missingBinding(Spec.Model.self, "owned execution")
                    }
                    if owner._turnIsCurrent(turn), try !visit(.capacityRejected(action)) { throw EndOfRow.stop }
                    return
                }
                try evaluating(action) {
                    try Spec.visitOwn(models, resuming: cursor ?? fronts?.choiceAttempt, services: services, {
                        guard try Spec._takeOwnerTurn(turn, on: &$0, services: services, choices: $1, assertions: $2) else {
                            throw Refusal(reason: "The process cannot take this turn")
                        }
                    }) {
                        try publish($0, from: models, on: shape.routes, as: action, site: number, ownerTurn: true,
                                resuming: cursor, services: services, visit)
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
            let demand: LinkSlots
            if !member.isLinked || publishing != nil || shape.routes.hasBindings(for: box) {
                guard let site = try position.address(number, box: box) else { return }
                demand = Spec._sends(site)
            } else {
                demand = .none
            }
            // Only the member knows which typed bindings the selected site offers.
            // Admit each there, before the turn starts, preserving the copy and action.
            func memberRoom() throws -> Bool {
                try room() && admits(demand: demand, on: wires, from: models, publishing: publishing)
            }
            var attempted = false
            var blocked = false
            var successful = false
            // The first successful binding answers a live read even when the
            // consumer immediately stops. An unattempted network guard is unknown.
            defer {
                if let inspected, !blocked, attempted || models.members[box].turnsDecideIdleness {
                    inspected(.init(index: box, copy: position.copy), position.turn, successful)
                }
            }
            try member.inside(models.members[box], box, rest, selected, cursor, services, fronts, memberRoom) { action, event in
                switch event {
                case .attempt: attempted = true
                case .capacityRejected: blocked = true
                case .step: successful = true
                }
                try publish(event, from: models, on: shape.routes, as: action, site: number,
                            resuming: cursor, services: services, visit)
            }
            return
        }
    }

    func evaluating(_ action: Action, _ body: () throws -> Void) throws {
        do { try body() } catch let reason as NativeMachineEvaluationError where reason.isModelEvaluationFailure {
            throw MachineActionEvaluationFailure(action: action, reason: reason)
        }
    }

    /// Reserve against the pre-state. All branches of an operation share the same
    /// bound, including a handler that happens to say nothing on this occurrence.
    @_documentation(visibility: internal)
    public func _hasDeliveryRoom(_ action: Action) throws -> Bool {
        guard self.owned == nil else { return true }
        let models = self.models
        return try admits(demand: Spec._sends(action), on: shape(for: models.members).wires, from: models)
    }

    func admits(demand: LinkSlots, on wires: [SystemWire<Spec>], from models: SystemModels, publishing: Int? = nil) throws -> Bool {
        if demand.sendsNothing { return true }
        // A missing plan cannot justify suppressing an occurrence, even if a
        // different port would refuse for lack of room.
        guard demand.counted else { throw ModelCompositionError.exceededQueueBound }
        for destination in demand.nested {
            var members = models.members
            for box in destination.path.dropLast() {
                guard members.indices.contains(box), let child = members[box].base as? any ScheduledSystem else {
                    throw ModelCompositionError.invalidInboxPath(destination.path)
                }
                members = child.members
            }
            guard let box = destination.path.last, members.indices.contains(box),
                  let queue = members[box].driver?.queues.inbox else {
                throw ModelCompositionError.invalidInboxPath(destination.path)
            }
            guard queue.hasRoom(for: destination.count) else {
                return false
            }
        }
        let queues = models.queues
        for (index, wire) in wires.enumerated() {
            guard let port = index == publishing ? wire.outputPort : wire.port else { continue }
            let count = demand[port]
            guard queues[index].hasRoom(for: count) else {
                return false
            }
        }
        return true
    }

    private func receiverPlan(_ index: Int, from models: SystemModels, on wires: [SystemWire<Spec>]) throws -> ReceiverDemand? {
        let wire = wires[index]
        let site = try wire.admissionSite(index + 1, in: models.queues[index])
        let bounds = Spec._sends(site)
        // The driver reserves its own outbox. The owner checks only sends
        // through supplied doors and nested handlers in this same binding.
        guard try admits(demand: bounds, on: wires, from: models) else { return nil }
        let target = wire.carried == nil ? nil : wire.counterpart
        return try ReceiverDemand(publishing: target.map { wires[$0] }, bounds: bounds)
    }

    private func delivery(on index: Int, from models: SystemModels, routes: SystemRoutes<Spec>, room: () throws -> Bool,
                          resuming cursor: _AuthoredCursor?, services: ServiceCalls?,
                          fronts: LinkedSource<Spec>?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws -> Front? {
        let wire = routes.wires[index]
        guard try visit(.attempt(wire.delivery)) else { throw EndOfRow.stop }
        guard models.queues[index].count > 0 else { return nil }
        let prior = cursor == nil ? fronts?.takeFront(index) : nil
        guard try room(), let demand = try prior?.plan ?? receiverPlan(index, from: models, on: routes.wires) else {
            if try !visit(.capacityRejected(wire.delivery)) { throw EndOfRow.stop }
            return .noRoom
        }
        let target = wire.carried == nil ? nil : wire.counterpart
        var front = Front.refused
        func accept(_ event: SystemBoxEvent) throws {
            if case .attempt = event { return }
            if case .capacityRejected = event, front != .accepted { front = .noRoom }
            if case .step = event { front = .accepted }
            try publish(event, from: models, on: routes, as: wire.delivery, site: index + 1,
                        outbox: target, resuming: cursor, services: services, visit)
        }
        try evaluating(wire.delivery) {
            var attempt = cursor
            if let prior {
                guard let first = prior.first else { return }
                // A rejected choice also occupies its place in the row. A
                // preflight rejection outside the cursor has no continuation.
                try accept(first)
                let choices: ChoiceScript?
                switch first {
                case .step(let step, _, _, _): choices = step.choices
                case .capacityRejected(let rejected): choices = rejected
                case .attempt: throw ModelCompositionError.invalidEvidence(owner: Spec.name, site: index + 1, problem: .incompleteDelivery)
                }
                guard let choices, choices.advance() else { return }
                attempt = _AuthoredCursor(script: choices)
            }
            try wire.visitReceiver(models, demand: demand, resuming: attempt ?? fronts?.choiceAttempt, services: services, accept)
        }
        return front
    }

    func publish(_ event: SystemBoxEvent, from models: SystemModels, on routes: SystemRoutes<Spec>,
                 as action: Action, site: Int?, ownerTurn: Bool = false, outbox: Int? = nil,
                 resuming cursor: _AuthoredCursor?, services: ServiceCalls?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        func yield(_ event: MachineOutcome<Self>) throws {
            if try !visit(event) { throw EndOfRow.stop }
        }
        switch event {
        case .attempt: try yield(.attempt(action))
        case .capacityRejected: try yield(.capacityRejected(action))
        case .step(let step, let branch, let taken, let nested):
            try evaluating(action) {
                let wires = routes.wires
                let leases = step.acknowledged ?? self.leases
                let delivered = try step.driver.map { driver -> (SystemWire<Spec>, any PhysicalDriver) in
                    guard let site, wires.indices.contains(site - 1) else {
                        throw ModelCompositionError.invalidEvidence(owner: Spec.name, site: site, problem: .invalidDeliverySite)
                    }
                    return (wires[site - 1], driver)
                }
                try Spec.settle(step, from: models, services: services, resuming: cursor, handlers: routes.handlers) { event in
                    guard case .step(let settled, _, let consumed, _) = event else {
                        if case .capacityRejected = event { try yield(.capacityRejected(action)) }
                        return
                    }
                    let checked = cursor?.carriesReceipt != false
                    let routed = try routing(settled, from: models, on: routes, delivered: delivered, leases: leases, includePosts: checked)
                    // The owner's process can move through a handler or a queued send alone.
                    // Keep raw successes for readiness and replay, and explicit member loops visible.
                    var result = MachineStep<Self>(action: action, successor: routed.member, inside: site,
                                                   outputs: routed.outputs, reply: step.reply, branch: branch,
                                                   choices: settled.choices)
                    if ownerTurn { result.settleOwnerTurn(from: self) }
                    if checked {
                        var posts = routed.posts
                        if let outbox, !step.published.isEmpty {
                            let members = Spec.members
                            posts += step.published.map { wires[outbox].publication($0, in: members) }
                        }
                        result.binding = .live(settled.choices, .init(taken: consumed.isEmpty ? taken : taken + consumed, nested: nested,
                                                     inside: site, outputs: routed.outputs, posts: posts, reply: step.reply,
                                                     choice: settled.choices?.recorded(inside: site)))
                    }
                    try yield(.step(result))
                }
            }
        }
    }

    typealias Routed = (member: Self, outputs: [TransitionEffectObservation], posts: [_WirePost])

    /// The child operation and its handlers have already finished. Only
    /// apply the recorded sends at the enclosing recipient.
    func posting(_ requests: [_AuthoredRequest], includePosts: Bool) throws
        -> (member: any SystemMemberMachine, outputs: [TransitionEffectObservation], posts: [_WirePost]) {
        let models = self.installed
        let box = Spec.members.count
        let step = SystemBoxStep(members: [], requests: requests.map { SystemBoxRequest(box: box, made: $0) })
        let result = try routing(step, from: models, on: shape(for: models.members).routes,
                                 delivered: nil, leases: self.leases, includePosts: includePosts)
        return (result.member, result.outputs, result.posts)
    }

    /// Nested and top-level turns commit the same complete batch or roll it back.
    private func routing(_ settled: SystemBoxStep, from models: SystemModels, on original: SystemRoutes<Spec>,
                         delivered: (SystemWire<Spec>, any PhysicalDriver)?, leases: LinkedLeases, includePosts: Bool) throws -> Routed {
        var members = models.members
        for box in settled.members { members[box.box] = box.member }
        var routes = original
        if !Self.hasFixedShape { routes.bind(members) }
        // An output handler may retire its sender as part of this same turn.
        if let (wire, driver) = delivered {
            let box = wire.linkedMember, copy = wire.copyNumber
            let present = Self.hasFixedShape || routes.receiver(for: box, copy: copy) != nil
            let retained = leases.hasOutstanding(at: SystemWire<Spec>.endpoint(for: box, copy: copy))
            switch LeasePool.receiverReview(copy: copy != nil, present: present, reset: false, directed: retained) {
            case .keep: try members[box].updateDriver(for: copy, role: Spec.members[box].role) { _, _ in driver }
            case .revoke: break
            case .replace, .invalid: throw ModelCompositionError.invalidWire(role: Spec.members[box].role, copy: copy, problem: .invalidRetirement)
            }
        }
        for change in settled.members where Spec.members[change.box].isLinked {
            let box = change.box
            try members[box].installDrivers(at: box, from: models.members[box], on: routes)
        }
        var leases = leases
        var routed = try Spec.route(settled.requests, into: &members, routes: routes, leases: &leases, includePosts: includePosts)
        if !Self.hasFixedShape {
            Spec.retireOwnedCopies(from: models.members, to: members, leases: &leases, outputs: &routed.outputs)
        }
        let parts = SystemModels(members: members, configuration: settings, owner: settled.owner ?? self.owner, leases: leases)
        return try (Self(loading: parts), routed.outputs, routed.posts)
    }

    // MARK: Running

    // A running system is a `LiveMachine` (Runtime/LiveMachine.swift): `send` takes an outside input, then the inside
    // steps `SystemScheduling` picks until none can run, using the same binding visitor as exploration.

    /// Whether the system is idle, as the model decides it: no message waits on any of its wires, no inside step is
    /// enabled, and every member is idle, so no message waits at any depth inside it.
    public func isIdle(reading query: _AuthoredCursor.Query) throws -> Bool {
        if let root = self.owned {
            return try observeOwned(root, exhaustive: true, reuse: turns(for: query.binding)).isIdle
        }
        let models = self.models
        return try idle(models, on: shape(for: models.members), reading: query)
    }

    /// A member predicate observes only its own local turns. Preserve
    /// refusals as well as successes, without borrowing a sibling's sites.
    func memberReadiness(_ row: RowIdle?, at box: Int) throws -> RowIdle? {
        let role = WireStorage.Role(index: box, copy: nil)
        switch row {
        case .owned(let observed):
            let index = Spec.OwnAction.self == Never.self ? box : box + 1
            let turns = observed.turns.compactMap { $0.box == index && $0.copy == nil ? $0._memberSite : nil }
            return .owned(.init(turns: turns))
        case .linked(let observed): return .carried(observed.children[role] ?? [:])
        case .incomplete(let children, _): return .carried(children[role] ?? [:])
        case .carried(let sites):
            let models = self.models
            var readiness = RowReadiness(models)
            try readiness.restore(sites, from: self, on: shape(for: models.members), models: models)
            return .carried(readiness.children[role] ?? [:])
        case nil: return nil
        }
    }

    /// A claim can demand missing readiness. Optional capture may only
    /// consume the complete roster and the already established results.
    struct RowReadiness {
        private var seen: [Int]
        private var ready = Set<Int>()
        private(set) var enabled: [Int] = []

        init(_ models: SystemModels) { seen = Array(repeating: 0, count: models.members.count) }

        private(set) var children: [WireStorage.Role: [Int: Bool]] = [:]

        mutating func inspect(_ role: WireStorage.Role, _ site: Int, _ successful: Bool) {
            let box = role.index
            children[role, default: [:]][site] = successful
            seen[box] += 1
            if successful { ready.insert(box) }
        }

        /// A network can itself be a member. Its enclosing row saw this
        /// roster by site number, including its own turns and wire deliveries.
        mutating func restore(_ sites: [Int: Bool], from snapshot: SystemSnapshot, on shape: Shape, models: SystemModels) throws {
            enabled = sites.compactMap { $0.value ? $0.key : nil }.sorted()
            var offset = shape.wires.count + Spec._ownerTurnCount
            for (box, width) in shape.layout.memberCounts.enumerated() {
                for local in 0..<width {
                    guard let ready = sites[offset + local + 1] else { continue }
                    let site = try snapshot.memberSite(box: box, offset: local + 1, in: models.members)
                    inspect(.init(index: box, copy: site.copy), site.turn, ready)
                }
                offset += width
            }
        }

        mutating func observe(_ event: MachineOutcome<SystemSnapshot<Spec>>) {
            if case .step(let step) = event, let site = step.inside, enabled.last != site {
                enabled.append(site)
            }
        }

        private func observedMember(_ box: Int, state: SystemMemberState, on shape: Shape) -> Bool? {
            guard seen[box] == shape.layout.memberCounts[box] || !Spec.members[box].hasProcess else { return nil }
            if !state.turnsDecideIdleness {
                for member in state.machines {
                    guard let nested = member as? any ScheduledSystem else { return nil }
                    if !nested.afterObservedTurns { return false }
                }
            }
            return !ready.contains(box)
        }

        func resolve(_ models: SystemModels, on shape: Shape, lengths: [Int],
                     missing: (Int, SystemMemberState) throws -> Bool?) rethrows -> Bool? {
            var membersIdle = true
            for box in models.members.indices {
                let state = models.members[box]
                guard let idle = try observedMember(box, state: state, on: shape) ?? missing(box, state) else { return nil }
                if !idle { membersIdle = false; break }
            }
            return SystemScheduling.isIdle(length: lengths, enabled: enabled, membersIdle: membersIdle)
        }

        func complete(_ models: SystemModels, on shape: Shape,
                      reading query: _AuthoredCursor.Query = .observation) throws -> LinkedReadiness {
            var results = children
            let idle = try resolve(models, on: shape, lengths: models.queues.map(\.count)) { box, state in
                let member = Spec.members[box]
                let localTurns = state.turnsDecideIdleness
                guard localTurns || member.machineType is any ScheduledSystem.Type else {
                    return try member.idle(state, box, query)
                }
                // A surrounding room guard can skip a site. Only the missing
                // sites still owe a local answer, independent of routing.
                let width = member.isCopies ? member.insideStepCount : shape.layout.memberCounts[box]
                func local<Child: SystemMemberMachine>(_ machine: Child, copy: Int?) throws -> Bool {
                    let role = WireStorage.Role(index: box, copy: copy)
                    let known = results[role] ?? [:]
                    if localTurns && known.count == width { return !known.values.contains(true) }
                    let parent = query.binding?.owner as? LinkedSource<Spec>
                    let pending = try parent?.member(machine, box: box, copy: copy)
                    if let network = machine as? any ScheduledSystem, !localTurns {
                        return try network.networkIdle(inspected: known, reading: pending?.query ?? query)
                    }
                    guard let child = machine as? any ScheduledSystem, let root = child.owned else {
                        return try machine.localIdle(inspected: known, resuming: pending?.cursor) { site, enabled in
                            results[role, default: [:]][site] = enabled
                        }
                    }
                    let answer = try child.observe(root, inspected: known, reading: pending?.query ?? query)
                    let enabled = Set(answer.turns.map(\.number))
                    for site in 1..<(width + 1) { results[role, default: [:]][site] = enabled.contains(site) }
                    return answer.isIdle
                }
                if let base = state.base { return try local(base, copy: nil) }
                return try state.copies.allSatisfy { try local($0.machine, copy: $0.number) }
            }
            guard let idle else { throw ModelCompositionError.missingBinding(Spec.Model.self, "idle observation") }
            return LinkedReadiness(isIdle: idle, children: results)
        }

        func observed(_ models: SystemModels, on shape: Shape) -> Bool? {
            let lengths = models.queues.map(\.count)
            if !SystemScheduling.isIdle(length: lengths, enabled: enabled, membersIdle: ready.isEmpty) { return false }
            // Optional reduction must never demand an unobserved operation.
            return resolve(models, on: shape, lengths: lengths) { _, _ in nil }
        }
    }

    func networkIdle(inspected: [Int: Bool], reading query: _AuthoredCursor.Query) throws -> Bool {
        let models = self.models
        return try observeLinked(models, on: shape(for: models.members), exhaustive: true, reading: query,
                                 inspectedSites: inspected, reception: { _, _ in }).isIdle
    }

    func idle(_ models: SystemModels, on shape: Shape, exhaustive: Bool = true,
              reading query: _AuthoredCursor.Query = .observation,
              reception: (Int, Front) -> Void = { _, _ in }) throws -> Bool {
        try observeLinked(models, on: shape, exhaustive: exhaustive, reading: query, reception: reception).isIdle
    }

    func observeLinked(_ models: SystemModels, on shape: Shape, exhaustive: Bool, reading query: _AuthoredCursor.Query,
                       inspectedSites: [Int: Bool] = [:], reception: (Int, Front) -> Void) throws -> LinkedReadiness {
        let lengths = models.queues.map(\.count)
        // A live read needs only one witness. In particular it must never deliver
        // a queued request to determine whether that same queue is empty.
        if !exhaustive, !SystemScheduling.isIdle(length: lengths, enabled: [], membersIdle: true) { return .init(isIdle: false) }
        let source = exhaustive ? linkedSource(reading: query) : nil
        if exhaustive, let prior = source == nil ? previousLinkedObservation(reading: query) : source?.observation {
            for (index, front) in prior.fronts { reception(index, front) }
            return prior.idle
        }
        var demand = source.map { LinkedSource<Spec>.Demand(order: $0.order) }
        var readiness = RowReadiness(models)
        if !inspectedSites.isEmpty {
            try readiness.restore(inspectedSites, from: self, on: shape, models: models)
        }
        // Only a pending expansion consumes the observed turns as physical evidence.
        try visitBindings(.linked(models, shape), selected: nil, room: { true }, inputs: false,
                          resuming: source == nil ? .readiness : nil, qualified: true, inspectedSites: inspectedSites,
                          fronts: source, reception: { index, front in
            demand?.fronts.append((index, front))
            reception(index, front)
        }, inspected: { readiness.inspect($0, $1, $2) }) { event in
            demand?.events?.record(event)
            readiness.observe(event)
            return exhaustive || readiness.enabled.isEmpty
        }
        if !exhaustive && !readiness.enabled.isEmpty { return .init(isIdle: false, children: readiness.children) }
        let idle = try readiness.complete(models, on: shape, reading: query)
        demand?.idle = idle
        if let source, let complete = demand { source.demand.withLock { $0.prior = complete } }
        return idle
    }

    /// Whether the receiver of some wire refuses the message at the front of its queue, as the model decides it: the
    /// built-in claim `NoUnacceptedMessage` fails. A delivery held back by the capacity rule is not a refusal.
    func refusesAFront(from models: SystemModels, on shape: Shape, checked: [Int: Front] = [:],
                       reading query: _AuthoredCursor.Query = .observation) throws -> Bool {
        let source = linkedSource(reading: query)
        return try shape.wires.indices.contains { index in
            let queue = models.queues[index]
            guard queue.count > 0 else { return false }
            let wire = shape.wires[index]
            func accepts() throws -> Bool {
                do {
                    try wire.visitReceiver(models, demand: .acceptance, resuming: source?.choiceAttempt) { _ in }
                    return false
                } catch ReceiverDemand.Accepted.front {
                    return true
                }
            }
            var status = checked[index] ?? source?.observed(index)
            if let source, status == nil, let plan = try receiverPlan(index, from: models, on: shape.wires) {
                status = try source.probe(index, on: wire, from: models, receiving: plan, accepts: accepts)
            }
            switch status {
            case .accepted: return false
            case .refused: return true
            case .noRoom, nil: return try SystemScheduling.isUnaccepted(queued: queue.count, accepted: accepts())
            }
        }
    }
}

/// A composed model keeps its own value. The checked specification supplies
/// its legal starts, actions and output type to the same application runner.
extension SystemMemberModel {
    public init<S: SystemSpecification>(configuredWith settings: S.Configuration) throws
        where _SwiftTLACheckerSubject == SystemSnapshot<S> {
        self = try SystemSnapshot<S>(configuredWith: settings).applicationValue
    }

    public init<S: SystemSpecification>(configuredWith settings: S.Configuration,
                                        using generator: inout some RandomNumberGenerator) throws
        where _SwiftTLACheckerSubject == SystemSnapshot<S> {
        self = try SystemSnapshot<S>(configuredWith: settings, using: &generator).applicationValue
    }

    public init<S: SystemSpecification>(using generator: inout some RandomNumberGenerator) throws
        where _SwiftTLACheckerSubject == SystemSnapshot<S>, S.Configuration == EmptyModelConfiguration {
        try self.init(configuredWith: EmptyModelConfiguration(), using: &generator)
    }

    public func isEnabled<S: SystemSpecification>(_ input: S.Action) throws -> Bool
        where _SwiftTLACheckerSubject == SystemSnapshot<S> {
        try SystemSnapshot<S>.installedValue(self).isEnabled(input)
    }

    public func connect<S: SystemSpecification>(
        _ receive: @escaping (S.Output, Self) -> Void,
        isolation: isolated any Actor = #isolation
    ) throws -> MachineSession<SystemSnapshot<S>>
        where _SwiftTLACheckerSubject == SystemSnapshot<S> {
        try SystemSnapshot<S>.installedValue(self).connect(receive, isolation: isolation)
    }

    @discardableResult
    public mutating func send<S: SystemSpecification>(_ input: S.Action) throws -> [S.Output]
        where _SwiftTLACheckerSubject == SystemSnapshot<S> {
        var generator = SystemRandomNumberGenerator()
        return try send(input, using: &generator)
    }

    @discardableResult
    public mutating func send<S: SystemSpecification>(_ input: S.Action, using generator: inout some RandomNumberGenerator) throws -> [S.Output]
        where _SwiftTLACheckerSubject == SystemSnapshot<S> {
        var subject = try SystemSnapshot<S>.installedValue(self)
        defer { self = subject.applicationValue }
        return try subject.send(input, using: &generator)
    }
}

/// A system as an application runs it. A handler receives the holder's outputs and authored value.
extension SystemSnapshot: LiveMachine {
    public typealias Output = Spec.Output

    /// Only the holder's own inputs can be sent from outside.
    public static func _isInput(_ action: Action) -> Bool { Spec._isInput(action) }

    public static func _notAnInput(_: Action) -> any Error { LinkedDoorError.cannotSend(String(describing: Spec.Model.self)) }

    /// A replay can select a scheduled turn by its action. A send requires a declared input.
    func visitLive(_ action: Action, inputOnly: Bool, resuming cursor: _AuthoredCursor? = nil,
                   services: ServiceCalls? = nil, admitted: Bool = false,
                   _ accept: (MachineStep<Self>) throws -> Bool) throws {
        func visit(_ event: MachineOutcome<Self>) throws -> Bool {
            guard case .step(let step) = event, step.visible else { return true }
            return try accept(step)
        }
        do {
            guard !inputOnly || Self._isInput(action) else { throw Self._notAnInput(action) }
            try visitBindings(row, selected: action, room: { true }, resuming: cursor, source: admitted ? .bound : .external,
                              inputsOnly: inputOnly, services: services, visit)
        } catch let failure as MachineActionEvaluationFailure<Action> { throw failure.reason }
    }

    public static func _liveOutput(_ request: TransitionEffectObservation) throws -> Spec.Output {
        try Spec.output(request)
    }

    public var _liveState: Spec.Model {
        get throws { try attachingTransport(to: Self.model(at: snapshot, exhaustive: false)) }
    }
}

struct SystemStepLayout: Sendable {
    var count: Int
    var memberCounts: [Int] = []
    var runners: [Set<Int>] = []
    var answers: Set<Int> = []
    var exempt: Set<Int> = []
    /// Only requested for a changing roster with a strong promise.
    var addresses: [_OwnedTurn?] = []

    static func owned<Root: _LinkedComposable>(_ root: Root, identifying: Bool) -> Self {
        var addresses: [_OwnedTurn?] = []
        let count = root._turnSites { turn in
            guard let site = turn as? _OwnedTurn else { return }
            if identifying { site.record(in: &addresses) }
        }
        if identifying { while addresses.count < count { addresses.append(nil) } }
        return Self(count: count, addresses: addresses)
    }
}

protocol ScheduledSystem: LiveMachine, Hashable where Identity == Self {
    var owner: NetworkOwner { get }
    var transport: WireStorage { get }
    var members: [SystemMemberState] { get }
    var owned: (any _LinkedComposable)? { get }
    var queues: [Mailbox<TransitionEffectObservation>] { get }
    var leases: LinkedLeases { get }
    var settings: SystemConfiguration { get }
    var afterObservedTurns: Bool { get }
    func networkIdle(inspected: [Int: Bool], reading query: _AuthoredCursor.Query) throws -> Bool
    func observe(_ root: any _LinkedComposable, inspected: [Int: Bool], reading query: _AuthoredCursor.Query) throws -> _OwnedReadiness
    mutating func install(_ parts: [SystemMemberState]) throws
    func visitLive(_ action: Action, inputOnly: Bool, resuming cursor: _AuthoredCursor?,
                   services: ServiceCalls?, admitted: Bool,
                   _ accept: (MachineStep<Self>) throws -> Bool) throws
    associatedtype Row
    func schedulingRow(identifying: Bool) -> (Row, SystemStepLayout)
    func visitSite(_ number: Int, on row: Row, for selected: Action?, resuming cursor: _AuthoredCursor?,
                   services: ServiceCalls?, room: () throws -> Bool, _ visit: (MachineOutcome<Self>) throws -> Bool) throws
    func routingSite(_ site: Int) throws -> _OwnedTurn?
    func schedulingLayout(identifying: Bool) -> SystemStepLayout
    func projection(layout: SystemProjection) throws -> TLAStateProjection
    var layout: SystemStepLayout { get }
    /// Whether the system's wires and step numbering are the same in every state.
    static var hasFixedShape: Bool { get }
    /// Whether the system has an input: an action of its own or of a member that it passes through.
    static var declaresInput: Bool { get }
}

extension SystemSnapshot {
    static var hasFixedShape: Bool { Spec.members.allSatisfy(\.hasFixedShape) }
}

/// By system type: the shape of a system whose shape never changes, or `Changing` for a system with copies.
private let fixedSystemShapes = Locked<[ObjectIdentifier: any Sendable]>([:])

/// Marks a system type whose shape changes with its copies, so it is built in each state.
private struct Changing: Sendable {}

extension SystemSnapshot: ScheduledSystem {
    static var declaresInput: Bool { !Spec._ownerInputs.isEmpty }
}

private extension SystemWire {
    func address(_ site: Int) -> _OwnedTurn {
        _OwnedTurn(number: site, box: -1, turn: declaration + 1, copy: copyNumber)
    }

    func admissionSite(_ site: Int, in queue: any WireMailbox) throws -> _OwnedTurn {
        var bound = address(site)
        if carried != nil, queue.count > 0 {
            guard let receiving else { throw ModelCompositionError.unknownTurn(role: Spec.members[linkedMember].role, site: site) }
            bound._receiving = try receiving(queue)
        }
        return bound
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

extension SystemSnapshot {
    private func memberSite(box: Int, offset: Int, in parts: [SystemMemberState]) throws -> MemberSite {
        let member = Spec.members[box], state = parts[box]
        if member.isCopies {
            let width = member.insideStepCount
            guard width > 0, state.copies.indices.contains((offset - 1) / width) else {
                throw ModelCompositionError.unknownTurn(role: member.role, site: offset)
            }
            let copy = state.copies[(offset - 1) / width]
            return MemberSite(machine: copy.machine, copy: copy.number, turn: (offset - 1) % width + 1)
        }
        guard let instance = state.base else { throw ModelCompositionError.expectedSingle(role: member.role) }
        return MemberSite(machine: instance, copy: nil, turn: offset)
    }

    func routingSite(_ site: Int) throws -> _OwnedTurn? {
        guard site > 0 else { throw ModelCompositionError.unknownTurn(role: Spec.name, site: site) }
        if let root = self.owned {
            var selected: _OwnedTurn?
            _ = root._turnSites { turn in
                if let owned = turn as? _OwnedTurn, owned.number == site { selected = owned }
            }
            return selected
        }
        let parts = self.members
        let shape = shape(for: parts)
        let wires = shape.wires
        if site <= wires.count {
            let wire = wires[site - 1]
            guard wire.carried != nil else { return wire.address(site) }
            guard let inbox = parts[wire.linkedMember].driver(for: wire.copyNumber)?.queues.inbox else {
                throw ModelCompositionError.invalidWire(role: Spec.members[wire.linkedMember].role, copy: wire.copyNumber, problem: .missingInbox)
            }
            return try wire.admissionSite(site, in: inbox)
        }
        var rest = site - wires.count
        if rest <= Spec._ownerTurnCount { return .init(number: site, box: 0, turn: rest) }
        rest -= Spec._ownerTurnCount
        for (box, width) in shape.layout.memberCounts.enumerated() {
            if rest > width { rest -= width; continue }
            return try memberSite(box: box, offset: rest, in: parts).address(site, box: box)
        }
        throw ModelCompositionError.unknownTurn(role: Spec.name, site: site)
    }
}
