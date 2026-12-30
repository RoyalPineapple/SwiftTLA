/// A checked declaration slot, scoped to the owner that made the send.
/// The label accompanies the slot for formal projection and diagnostics.
@_documentation(visibility: internal)
public enum _LinkTarget: Hashable, Sendable {
    case member(Int, String)
    case requirement(Int, String)

    var name: String {
        switch self {
        case .member(_, let name), .requirement(_, let name): name
        }
    }
}

/// A binding carries a declaration path only. Never store a Swift key path in a snapshot.
@_documentation(visibility: internal)
public struct SystemLinkReference: Sendable {
    let box: Int
    let source: _LinkTarget
    let destination: _LinkTarget
    var requirement: String { source.name }
    var target: String { destination.name }

    public init(box: Int, requirement: _LinkTarget, target: _LinkTarget) {
        self.box = box
        source = requirement
        destination = target
    }

    /// A root validates the ID pools once. Each child inherits those pools and only
    /// the links supplied at its own declaration. A live root has unbounded pools.
    public struct Start: Sendable {
        let supplied: Set<String>
        let pools: MemberIDPools

        public static let root = Self(supplied: [], pools: MemberIDPools())
    }
}

/// The declarations at one owner, before the Swift backend constructs the scheduler's
/// wire list. No value here enables a send. Every request still goes through its door.
@_documentation(visibility: internal)
public struct SystemLink: Equatable, Sendable {
    public typealias _Operations = Set<String>

    var role: String
    var producers: [String]
    var receives: Bool
    var handler: String?
    var dropped: Set<String>
    var capacity: Int
    var outboxCapacity: Int
    var returns: Bool
    /// Complete formal inputs for this physical service, or nil if any producer is unresolved.
    var operations: _Operations?

    public init(role: String, producers: [String], receives: Bool, handler: String?, dropped: Set<String>, capacity: Int,
                outboxCapacity: Int? = nil, returns: Bool = false, operations: Set<String>? = nil) {
        self.role = role
        self.producers = producers
        self.receives = receives
        self.handler = handler
        self.dropped = dropped
        self.capacity = capacity
        self.outboxCapacity = outboxCapacity ?? capacity
        self.returns = returns
        self.operations = operations
    }

    public static func _operations<M: SystemMemberMachine>(_ service: M.Type, direct: [String], forwarding: [Set<String>?]) -> Set<String>? {
        var result = Set<String>()
        let names = service._inputNames
        for input in direct {
            guard let name = names[input] else { return nil }
            result.insert(name)
        }
        for source in forwarding {
            guard let source else { return nil }
            result.formUnion(source)
        }
        return result
    }
}

extension SystemSnapshot {
    /// Compare the actual boxes, wires and bound handlers against the declaration ledger.
    /// A shared inbox occurs once even if multiple handlers write to it.
    static func validateRoutes(_ routes: [SystemLink]) throws {
        let members = Spec.members
        let roles = members.filter(\.isLinked).map(\.role)
        let declared = Spec.wires
        guard routes == Spec._links, roles == routes.map(\.role), Set(roles).count == roles.count,
              declared.count == routes.reduce(0, { $0 + ($1.receives ? 1 : 0) + ($1.handler == nil && !$1.returns ? 0 : 1) })
        else { throw LinkedPlanError.invalid }
        for route in routes {
            guard let index = members.firstIndex(where: { $0.role == route.role }) else { throw LinkedPlanError.invalid }
            let wires = declared.filter { $0.linkedMember == index }
            let inputs = wires.filter { $0.carried != nil }
            let replies = wires.filter { $0.carried == nil }
            guard inputs.allSatisfy({ $0.capacity == route.capacity }),
                  replies.allSatisfy({ $0.capacity == route.outboxCapacity }),
                  inputs.count == (route.receives ? 1 : 0),
                  inputs.allSatisfy({ $0.sender == members.count && $0.carried == LinkedDoorSend.effectName(route.role) }),
                  replies.count == (route.handler == nil && !route.returns ? 0 : 1),
                  replies.allSatisfy({ $0.sender == index && $0.dropped == route.dropped && $0.handlerName == route.handler })
            else { throw LinkedPlanError.invalid }
        }
    }
}

private extension TransitionEffectObservation {
    func doorCall() throws -> FormalActionCall {
        guard LinkedDoorSend.isDoorMessage(self), let first = arguments.first,
              case .string(let action) = try first.formalValue else { throw LinkedPlanError.unsupported }
        return try FormalActionCall(name: action, arguments: arguments.dropFirst().map { try $0.formalValue })
    }
}

struct LinkedNode: Sendable {
    typealias ReadHead = @Sendable (any WireMailbox, Int?, LinkedLeases) throws -> FormalActionCall
    var readHead: ReadHead?

    let path: String
    let index: Int
    var starts: [SystemMemberState]
    var route: SystemLink?
    let copies: Bool
    let bounds: [String: Int]
    /// Positions in the member's Property.allCases, independent of the enclosing declaration.
    var selection: Set<Int>
    var children: [LinkedNode]
    var reason: String?
    let observations: @Sendable (SystemMemberState, Set<Int>, _AuthoredCursor.Query) throws -> LinkedObservation

    var discarded: Set<String> { route?.dropped ?? [] }

    /// Only output cases the actual owner discards before enqueueing
    /// are invisible. Preserve addressed calls, retirement and ordered return batches.
    func visible(_ outputs: [TransitionEffectObservation]) -> [TransitionEffectObservation] {
        guard let discarded = route?.dropped, !discarded.isEmpty else { return outputs }
        return outputs.filter { effect in
            effect.address != nil || effect.retirement != nil || LinkedDoorSend.isDoorMessage(effect)
                || effect.baseName.hasPrefix("_return_") || !discarded.contains(effect.baseName)
        }
    }

    func observe(_ state: SystemMemberState, reading query: _AuthoredCursor.Query) throws -> LinkedObservation {
        try observations(state, selection, query)
    }
}

protocol LinkedProvider: ScheduledSystem, SystemMemberMachine {
    associatedtype Declaration: SystemSpecification
    var applicationValue: SystemModel { get }
    static var requiredLinks: Set<String> { get }
    static var hasTransport: Bool { get }
    static func mounting(_ value: Any, on storage: WireStorage) throws -> any SystemMemberMachine
    static func recipient(_ hops: ArraySlice<LinkedReturnAddress.Hop>, service: String, from role: String) -> [Int]?
    func posting(_ requests: [_AuthoredRequest], includePosts: Bool) throws
        -> (member: any SystemMemberMachine, outputs: [TransitionEffectObservation], posts: [_WirePost])
    func returning(_ message: any Sendable, to address: LinkedReturnAddress,
                   through boxes: ArraySlice<Int>) throws -> any SystemMemberMachine
    static func verify<M: StateMachine>(initial: [M], property: M.Property?, turns: [RecordedTurn]) throws
    func topology(_ starts: [Self], selection: Set<Int>, prefix: String, discovering: Bool) throws -> [LinkedNode]
    func visitReduction(resuming cursor: _AuthoredCursor?, allowing input: (any Sendable) throws -> FormalActionCall?,
                        _ yield: (LinkedInteraction, SystemMemberState) throws -> Void) throws
    func queues(for members: [SystemMemberState]) -> [Mailbox<TransitionEffectObservation>]
    func ownerFields() throws -> [TLARecord.Field]
    var comparisonTypes: [any SystemMemberMachine.Type] { get }
    func comparisonRecords(_ plan: LinkedSearch) throws -> [TLARecord]
}

extension LinkedProvider {
    /// Every start for one role must share its concrete owner, even for
    /// a family whose first instances appear after discovery has begun.
    func childTopology(_ states: [SystemMemberState], selection: Set<Int>, prefix: String,
                       discovering: Bool, mismatch: LinkedPlanError) throws -> [LinkedNode] {
        let starts = try states.map { state in
            guard let start = state.base as? Self else { throw mismatch }
            return start
        }
        return try topology(starts, selection: selection, prefix: prefix, discovering: discovering)
    }
}

extension SystemSnapshot: LinkedProvider {
    typealias Declaration = Spec
    static var requiredLinks: Set<String> { Set(Spec._requirements) }
    static var hasTransport: Bool {
        Spec._hasLinkedMembers && Spec.members.contains(where: \.hasTransport)
    }

    static func mounting(_ value: Any, on storage: WireStorage) throws -> any SystemMemberMachine {
        guard let model = value as? Spec.Model else {
            throw ModelCompositionError.typeMismatch("mounted owner", Spec.Model.self, type(of: value))
        }
        if !Spec._hasLinkedMembers {
            guard let root = model as? any _LinkedComposable else {
                throw ModelCompositionError.missingBinding(Spec.Model.self, "owned execution")
            }
            return Self(owned: root, configuration: storage.configuration)
        }
        return Self(owner: NetworkOwner(model), transport: storage)
    }

    static func verify<M: StateMachine>(initial: [M], property: M.Property?, turns: [RecordedTurn]) throws {
        guard let starts = initial as? [Self] else { throw LinkedPlanError.replay }
        let goal = try property.map { value -> Property in
            guard let claimed = value as? Property else { throw LinkedPlanError.replay }
            return claimed
        }
        var subject = try replayStart(in: starts, matching: turns.first)
        try subject.replay(afterStart: turns.dropFirst())
        try subject.validateFinding(goal, after: turns.count - 1)
    }

    /// Resolve every owner and every legal start before any exploration. Mutual sends
    /// stay visible as typed messages. No caller assumes its peer's result.
    func topology(_ starts: [Self], selection: Set<Int>, prefix: String, discovering: Bool = true) throws -> [LinkedNode] {
        if owned != nil { return [] }
        let properties = Array(Property.allCases)
        let selected = Set(selection.map { properties[$0] })
        let routes = Spec._links
        try Self.validateRoutes(routes)
        let wires = Spec.wires
        let rosters = try starts.map { start in
            try Task.checkCancellation()
            return start.members
        }
        var nodes: [LinkedNode] = []
        for (index, member) in Spec.members.enumerated() {
            try Task.checkCancellation()
            let path = prefix + member.role
            let initial: [SystemMemberState]
            if member.isCopies {
                guard member.isLinked else { continue }
                initial = rosters.flatMap { roster in
                    roster[index].copies.map { SystemMemberState($0.machine) }
                }
            } else {
                initial = rosters.map { $0[index] }
            }
            var children: [LinkedNode] = []
            let machine = initial.first?.base
            let selections = Set(member.claims.properties.enumerated().compactMap { index, claim in
                claim.map(selected.contains) == true ? index : nil
            })
            if let nested = machine as? any LinkedProvider {
                children = try nested.childTopology(initial, selection: selections, prefix: path + ".",
                                                    discovering: discovering, mismatch: .invalid)
            }
            guard member.isLinked || !children.isEmpty else { continue }
            let route = routes.first { $0.role == member.role }
            let waiting = member.isCopies && discovering && initial.isEmpty
            let reason = member.hasProcess ? "process scheduling" : (initial.isEmpty && !waiting ? "no compatible starts" : nil)
            let readHead: LinkedNode.ReadHead?
            if let wire = wires.first(where: { $0.linkedMember == index && $0.carried != nil }) {
                readHead = { queue, copy, leases in
                    let input: SystemWire<Spec>
                    if let copy {
                        guard let bind = wire.bind else { throw LinkedPlanError.invalid }
                        input = bind(copy)
                    } else {
                        input = wire
                    }
                    return try input.read(queue, 0, leases).doorCall()
                }
            } else {
                readHead = nil
            }
            nodes.append(LinkedNode(readHead: readHead, path: path, index: index, starts: initial, route: route, copies: member.isCopies,
                                    bounds: settings.pools.bounds, selection: selections,
                                    children: children, reason: reason) { original, positions, query in
                let selected = Set(try positions.map { index in
                    guard member.claims.properties.indices.contains(index), let claim = member.claims.properties[index] else {
                        throw LinkedPlanError.invalid
                    }
                    return claim
                })
                var state = original
                if member.isCopies, let base = original.base {
                    // Child predicates are pointwise. Only the owner sees addresses and lifecycle.
                    state = SystemMemberState(copies: [SystemMemberCopy(number: 1, machine: base)])
                }
                guard try member.holdsConstraints(state, index, query) else { throw LinkedPlanError.unsupported }
                return LinkedObservation(refused: [],
                    failed: Set(try member.violated(state, selected, 1, index, query).compactMap { member.claims.properties.firstIndex(of: $0) }),
                    reached: Set(try member.reached(state, selected, index, query).compactMap { member.claims.properties.firstIndex(of: $0) }),
                    idle: try member.idle(state, index, query), unfinished: try state.machines.contains { try $0._hasUnfinishedProcess },
                    queues: (state.base as? any ScheduledSystem)?.queues.map(\.pending) ?? [])
            })
        }
        return nodes
    }
}

extension SystemSnapshot {
    /// The checked declarations behind a generated machine, including services whose
    /// code may change without changing the enclosing model's source.
    package var comparisonTypes: [any SystemMemberMachine.Type] {
        var types: [any SystemMemberMachine.Type] = [Self.self]
        for state in members {
            guard let machine = state.base else { continue }
            if let nested = machine as? any LinkedProvider {
                types += nested.comparisonTypes
            } else {
                types.append(Swift.type(of: machine))
            }
        }
        return types
    }

    func ownerFields() throws -> [TLARecord.Field] {
        let model = try Self.model(at: self, observing: .fields)
        return try Spec._ownerProjection(model, exported: false).entries.map {
            TLARecord.Field($0.token.description, $0.value)
        }
    }

    func comparisonRecords(_ plan: LinkedSearch) throws -> [TLARecord] {
        let members = Spec.members
        let fields = try ownerFields()
        var rows = [fields]
        let states = self.members
        for (index, member) in members.enumerated() {
            let variants = try plan.alternatives(at: index, key: states[index])
            guard !variants.isEmpty, rows.count <= 512 / variants.count else { throw LinkedPlanError.incomplete }
            rows = rows.flatMap { row in
                variants.map { value in
                    row + [.init(member.role, .record(value))]
                }
            }
        }
        var queues: [TLARecord.Field] = []
        for (wire, messages) in zip(Self.wires(for: states), self.queues(for: states)) {
            let name = members[wire.linkedMember].role + (wire.carried == nil ? "_outbox" : "_inbox")
            let values = try messages.pending.map { message -> TLAValue in
                guard wire.carried != nil else { return try message.formalValue }
                let call = try message.doorCall()
                var fields = [TLARecord.Field(call.name, .tuple(call.arguments))]
                if let address = message.address { fields.append(.init("_caller", address.formalValue)) }
                return .record(.init(fields))
            }
            queues.append(.init(name, .tuple(values)))
        }
        return rows.map { TLARecord($0 + queues) }
    }
}
