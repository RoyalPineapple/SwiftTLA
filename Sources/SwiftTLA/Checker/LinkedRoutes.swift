/// Install one member's typed outputs on its already updated value. The
/// generated accessor owns handler execution, ordering and observation.
public struct SystemHandler<Spec: SystemSpecification>: Sendable {
    let sender: Int
    let dropped: Set<String>
    let run: @Sendable (SystemModels, [TransitionEffectObservation], ServiceCalls?, ChoiceScript, _AuthoredCursor?, SystemBoxVisitor) throws -> Void

    public init<Sender: SystemMemberMachine & LiveMachine>(
        copiesFrom sender: Int, _: Sender.Type, dropping dropped: Set<String>,
        install: @escaping @Sendable (inout Spec.Model, [Sender.Output], MemberID<Sender.SystemModel>, ChoiceScript, _AuthoredAssertions?) throws -> Void
    ) {
        self.sender = sender
        self.dropped = dropped
        run = { models, messages, services, senderChoices, cursor, visit in
            guard let number = messages.first?.copyNumber, messages.allSatisfy({ $0.copyNumber == number }) else {
                throw ModelCompositionError.mixedCopyBatch(member: sender, copies: messages.map(\.copyNumber))
            }
            let outputs = try messages.map(Sender._liveOutput)
            let id = MemberID<Sender.SystemModel>(number: number)
            try Spec.visitOwn(models, continuing: senderChoices, resuming: cursor, services: services, {
                try install(&$0, outputs, id, $1, $2)
            }, visit)
        }
    }

    public init<Sender: SystemMemberMachine & LiveMachine>(
        from sender: Int, _: Sender.Type, dropping dropped: Set<String>,
        install: @escaping @Sendable (inout Spec.Model, [Sender.Output], ChoiceScript, _AuthoredAssertions?) throws -> Void
    ) {
        self.sender = sender
        self.dropped = dropped
        run = { models, messages, services, senderChoices, cursor, visit in
            let outputs = try messages.map(Sender._liveOutput)
            try Spec.visitOwn(models, continuing: senderChoices, resuming: cursor, services: services, {
                try install(&$0, outputs, $1, $2)
            }, visit)
        }
    }
}

/// A refusal check asks only for the first successful authored binding.
/// Stop after assertions and synchronous handlers, before storing or routing.
enum ReceiverDemand {
    case acceptance
    /// The unfiltered plan belongs to the receiver. A handler that drops
    /// cases supplies its own checked bound for the same physical FIFO.
    case delivery
    case retained(dropping: Set<Int>, count: Int)
    case unpublished

    init<Spec: SystemSpecification>(publishing target: SystemWire<Spec>?, bounds: LinkSlots) throws {
        guard let target else { self = .unpublished; return }
        guard !target.droppedIndices.isEmpty else { self = .delivery; return }
        guard let port = target.outputPort, port >= 0,
              bounds.counts.isEmpty || bounds.counts.indices.contains(port) else {
            throw ModelCompositionError.invalidPublicationPort(member: target.linkedMember, port: target.outputPort, available: bounds.counts.count)
        }
        let count = bounds[port]
        guard count >= 0 && count < LinkSlots.uncountable else { throw ModelCompositionError.exceededQueueBound }
        self = .retained(dropping: target.droppedIndices, count: count)
    }

    enum Accepted: Error { case front }

    func accepted() throws {
        if case .acceptance = self { throw Accepted.front }
    }
}

/// The wire slot is an index into the same mounted roster that delivery
/// visits. The checked declaration has at most one FIFO in each direction
/// per role and copy. A supplied port names its owner's existing inbox.
struct SystemRoutes<Spec: SystemSpecification>: Sendable {
    let handlers = Dictionary(Spec.handlers.map { ($0.sender, $0) }, uniquingKeysWith: { first, _ in first })
    private var inboxes: [WireStorage.Role: Int] = [:]
    private var publications: [WireStorage.Role: Int] = [:]
    private var references: [Int: [Int: SystemLinkReference]] = [:]
    private(set) var wires: [SystemWire<Spec>] = []

    init(_ members: [SystemMemberState]) {
        for binding in Spec._bindings {
            guard case .requirement(let slot, _) = binding.source else { preconditionFailure("Expected a required link") }
            references[binding.box, default: [:]][slot] = binding
        }
        bind(members)
    }

    mutating func bind(_ members: [SystemMemberState]) {
        inboxes.removeAll(keepingCapacity: true)
        publications.removeAll(keepingCapacity: true)
        wires = SystemSnapshot<Spec>.wires(for: members) { index, wire in
            let role = WireStorage.Role(index: wire.linkedMember, copy: wire.copyNumber)
            if wire.carried == nil { publications[role] = index } else { inboxes[role] = index }
        }
    }

    func binding(from box: Int, to destination: _LinkTarget?) -> SystemLinkReference? {
        guard case .requirement(let slot, _) = destination else { return nil }
        return references[box]?[slot]
    }

    func hasBindings(for box: Int) -> Bool { references[box] != nil }

    func receiver(for box: Int, copy: Int?) -> SystemWire<Spec>? {
        let role = WireStorage.Role(index: box, copy: copy)
        return (publications[role] ?? inboxes[role]).map { wires[$0] }
    }

    func outbox(for box: Int, copy: Int?) -> Int? {
        publications[.init(index: box, copy: copy)]
    }

    func destination(of request: TransitionEffectObservation, sender: Int, owner: Int) -> Int? {
        if sender == owner {
            guard case .member(let box, _) = request.destination else { return nil }
            return inboxes[.init(index: box, copy: request.copyNumber)]
        }
        return request.destination == nil ? outbox(for: sender, copy: request.copyNumber) : nil
    }
}

/// One wire of a system: an effect of one member arrives as an action of a member.
public struct SystemWire<Spec: SystemSpecification>: Sendable {
    var declaration = 0
    /// Only a publication discarded by the driver's output handler returns nil.
    typealias Post = @Sendable (any PhysicalDriver, TransitionEffectObservation) throws -> (any PhysicalDriver)?
    typealias Install = @Sendable (any SystemMemberMachine, Int, Int) throws -> any PhysicalDriver
    private typealias Label = @Sendable (any WireMailbox, Int, Int, LinkedLeases) throws -> TransitionEffectObservation
    private typealias Deliver = @Sendable (Self, SystemModels, ReceiverDemand, _AuthoredCursor?,
                                          ServiceCalls?, SystemBoxVisitor) throws -> Void

    let post: Post
    let install: Install
    private let label: Label
    private let deliver: Deliver
    var receiving: (@Sendable (any WireMailbox) throws -> Int)?

    /// A receiver process may also publish without taking an input.
    /// Both paths use the same typed outbox, including directed results.
    private static func publications<M: Model>(
        of _: M.Type, dropping dropped: Set<Int> = [],
        reply: @escaping @Sendable (M.StepReply, String?, Bool) throws -> TransitionEffectObservation?,
        receive: (@Sendable (Self, SystemModels, M.Output, ReceiverDemand, _AuthoredCursor?, ServiceCalls?, SystemBoxVisitor) throws -> Void)? = nil
    ) -> (Post, Label, Deliver) {
        typealias Outbox = Mailbox<Driver<M>.Publication>
        let post: Post = { physical, message in
            guard let driver = physical as? Driver<M> else {
                throw ModelCompositionError.typeMismatch("publishing driver", Driver<M>.self, type(of: physical))
            }
            if let address = message.address { throw ModelCompositionError.invalidReturnPath(address) }
            guard driver.receiver._swiftTLAOutputs._said.isEmpty else {
                throw ModelCompositionError.undrainedOutputs(receiver: String(reflecting: M.self))
            }
            return try driver.publishing(message.value(as: M.Output.self), dropping: dropped)
        }
        let label: Label = { queue, index, endpoint, leases in
            guard let outbox = queue as? Outbox else {
                throw ModelCompositionError.typeMismatch("outbox \(endpoint)", Outbox.self, type(of: queue))
            }
            switch outbox.pending[index] {
            case .event(let event): return M._Outputs._observation(event)
            case .reply(let ticket, let value):
                let call = try leases.call(at: endpoint, ticket: ticket)
                guard let address = leases.completion(call) else {
                    throw ModelCompositionError.invalidLease(endpoint: endpoint, ticket: ticket, problem: .noMatchingCompletion)
                }
                guard var message = try reply(value, address.operation, true) else {
                    throw ModelCompositionError.wrongReply(expected: address.operation, actual: nil)
                }
                message.lease = call
                message.address = address
                return message
            }
        }
        let deliver: Deliver = { wire, models, demand, cursor, services, visit in
            guard var driver = models.members[wire.linkedMember].driver(for: wire.copyNumber) as? Driver<M> else {
                throw ModelCompositionError.invalidWire(role: Spec.members[wire.linkedMember].role, copy: wire.copyNumber, problem: .missingDriver)
            }
            guard let publication = driver.outbox.pending.first else {
                throw ModelCompositionError.emptyMailbox(member: wire.linkedMember, output: true)
            }
            switch publication {
            case .event(let output):
                guard let receive else {
                    throw ModelCompositionError.invalidWire(role: Spec.members[wire.linkedMember].role,
                                                            copy: wire.copyNumber, problem: .missingHandler)
                }
                // The handler owns this turn's choices. Drain only the candidate.
                switch demand {
                case .acceptance: break
                case .delivery, .retained, .unpublished: _ = try driver.drain()
                }
                try receive(wire, models, output, demand, cursor, services) { event in
                    guard case .step(var step, let branch, let taken, let nested) = event else { return try visit(event) }
                    step.driver = driver
                    try visit(.step(step, branch: branch, taken: taken, nested: nested))
                }
            case .reply(let ticket, let value):
                var step = try wire.answer(models, ticket: ticket, value: value)
                try demand.accepted()
                // A reply has no handler. Its drain is the one physical attempt,
                // with an explicit empty choice script just like any other turn.
                try forEachSuccessor(of: driver, resuming: cursor, { driver, _ in _ = try driver.drain() }) { drained, choices in
                    step.choices = choices
                    step.driver = drained
                    try visit(.step(step))
                }
            }
        }
        return (post, label, deliver)
    }

    /// Opposite FIFO of this physical receiver, if it has both directions.
    var counterpart: Int?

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
    let droppedIndices: Set<Int>
    /// Each wire connects a linked member with its parent. The parent may have no stored box.
    let linkedMember: Int

    /// A declaration and concrete copy determine the physical endpoint.
    /// The order of live copies and aliases has no bearing on the identity.
    static func endpoint(for box: Int, copy: Int?) -> Int? {
        guard let copy else { return box }
        let (base, overflow) = copy.multipliedReportingOverflow(by: Spec.members.count)
        guard !overflow, copy > 0, base <= Int.max - box else { return nil }
        return base + box
    }

    var endpoint: Int {
        get throws {
            guard let id = Self.endpoint(for: linkedMember, copy: copyNumber) else {
                throw ModelCompositionError.invalidWire(role: Spec.members[linkedMember].role, copy: copyNumber, problem: .invalidEndpoint)
            }
            return id
        }
    }

    func queueField(in members: [SystemMember<Spec>]) -> String { "_queue_" + senderRole(in: members) + "_" + effect }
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
        case .invalid: throw ModelCompositionError.invalidLease(endpoint: call.address.endpoint, ticket: ticket, problem: .wrongCaller)
        case .retire: step = SystemBoxStep(members: [], requests: [])
        case .resume:
            step = try SystemSnapshot<Spec>.returnStep(value, to: receipt.value, through: call.caller.path[...], models: models)
        }
        step.acknowledged = leases
        return step
    }

    func visitReceiver(_ models: SystemModels, demand: ReceiverDemand, resuming cursor: _AuthoredCursor? = nil,
                       services: ServiceCalls? = nil, _ visit: SystemBoxVisitor) throws {
        try deliver(self, models, demand, cursor, services, visit)
    }

    @_documentation(visibility: internal)
    public init<M: Model>(returningFrom sender: Int, capacity: Int, delivery: Spec.Action, receiver: M.Type,
                          reply: @escaping @Sendable (M.StepReply, String?, Bool) throws -> TransitionEffectObservation?) {
        self.sender = sender
        carried = nil
        dropped = []
        droppedIndices = []
        linkedMember = sender
        self.capacity = capacity
        self.delivery = delivery
        install = Driver<M>.install
        (post, label, deliver) = Self.publications(of: receiver, reply: reply)
    }

    /// The wire from the holder to the `@Linked` member at `receiver`, which its `$member.send(_:)`
    /// calls fill: each message names one of the member's actions and its values, and its delivery is that action.
    public init<Receiver: SystemMemberMachine, M: Model>(
        sendingTo receiver: Int, _: Receiver.Type, from sender: Int, role: String, port: Int, capacity: Int,
        copy: MemberID<Receiver.SystemModel>? = nil, delivery: Spec.Action,
        receiver _: M.Type,
        input: @escaping @Sendable (Receiver.Action) throws -> M.StepInput,
        action: @escaping @Sendable (M.StepInput) throws -> Receiver.Action,
        operation: @escaping @Sendable (M.StepInput) -> Int,
        reply: @escaping @Sendable (M.StepReply, String?, Bool) throws -> TransitionEffectObservation?
    ) where Receiver.SystemModel == M {
        self.sender = sender
        self.port = copy == nil ? port : nil
        install = Driver<M>.install
        receiving = { queue in
            guard let inbox = queue as? Mailbox<Driver<M>.Request> else {
                throw ModelCompositionError.typeMismatch(role, Mailbox<Driver<M>.Request>.self, type(of: queue))
            }
            guard let head = inbox.pending.first else { throw ModelCompositionError.emptyMailbox(member: receiver, output: false) }
            return operation(head.input)
        }
        post = { physical, message in
            let sent = try LinkedDoorSend.action(message, as: Receiver.Action.self)
            let bound = try input(sent)
            guard try action(bound) == sent else { throw ModelCompositionError.unsupportedInput(M.self, sent) }
            guard var driver = physical as? Driver<M> else {
                throw ModelCompositionError.typeMismatch(role, Driver<M>.self, type(of: physical))
            }
            // The producer reserved this slot before writing, at input admission
            // or at the addressed send. A broken promise is a fault, never a veto.
            do {
                try driver.post(bound, ticket: message.lease?.address.ticket)
            } catch {
                throw ModelCompositionError.exceededQueueBound
            }
            return driver
        }
        label = { queue, index, endpoint, leases in
            guard let inbox = queue as? Mailbox<Driver<M>.Request> else {
                throw ModelCompositionError.typeMismatch(role, Mailbox<Driver<M>.Request>.self, type(of: queue))
            }
            let request = inbox.pending[index]
            let sent = try action(request.input)
            var message = try TransitionEffectObservation.door(sent, to: .member(receiver, role), call: Receiver._systemFormalCall(for: sent))
            if let ticket = request.ticket {
                let (call, address) = try leases.request(at: endpoint, ticket: ticket)
                message.address = address
                message.lease = call
            }
            return message
        }
        carried = LinkedDoorSend.effectName(role)
        dropped = []
        droppedIndices = []
        linkedMember = receiver
        self.capacity = capacity
        self.delivery = delivery
        deliver = { wire, models, demand, cursor, services, visit in
            // Bind the receiver and its FIFO at the same live roster index.
            let state = models.members[receiver]
            guard copy?.number == wire.copyNumber else {
                throw ModelCompositionError.copyMismatch(role: role, expected: copy?.number, actual: wire.copyNumber)
            }
            let index = try copy.map { id in
                guard let slot = state.copies.firstIndex(where: { $0.number == id.number }) else {
                    throw ModelCompositionError.missingCopy(role: role, id: id.description)
                }
                return slot
            }
            guard let value = index.map({ state.copies[$0].machine }) ?? state.base else {
                throw ModelCompositionError.expectedSingle(role: role)
            }
            guard let machine = value as? Receiver else {
                throw ModelCompositionError.typeMismatch(role, Receiver.self, type(of: value))
            }
            guard let driver = (index.map { state.copies[$0].driver } ?? state.driver) as? Driver<M> else {
                throw ModelCompositionError.invalidWire(role: role, copy: wire.copyNumber, problem: .missingDriver)
            }
            try driver.visitDelivery(machine, box: receiver, demand: demand, resuming: cursor, services: services,
                action: action, returnPath: ({ try wire.endpoint }, models.leases), reply: reply,
                replacing: { subject, requests in
                    if let index { return state.replacing(index, with: subject, requests: requests) }
                    return SystemMemberStep(member: SystemMemberState(subject), requests: requests)
                }, visit: visit)
        }
    }

    /// The wire from every output of the member at `sender` to the model's `@Outputs` method: `handler` runs the
    /// method on the whole model with the output as the member's typed `Output`, inside the same authored turn.
    public init<M: Model>(
        from sender: Int, receiver: M.Type,
        reply: @escaping @Sendable (M.StepReply, String?, Bool) throws -> TransitionEffectObservation?,
        method: String, location: AuthoredBranchLocation?,
        handler: @escaping @Sendable (inout Spec.Model, M.Output, ChoiceScript?, _AuthoredAssertions?) throws -> Void,
        dropping dropped: [_OutputCase<M.Output>] = [], capacity: Int, delivery: Spec.Action,
        outputPort: Int
    ) {
        self.sender = sender
        handlerName = method
        self.outputPort = outputPort
        carried = nil
        self.dropped = Set(dropped.map(\.name))
        droppedIndices = Set(dropped.map(\.index))
        linkedMember = sender
        self.capacity = capacity
        self.delivery = delivery
        install = Driver<M>.install
        (post, label, deliver) = Self.publications(
            of: receiver, dropping: droppedIndices, reply: reply
        ) { wire, models, output, demand, cursor, services, visit in
            try Spec.visitOwn(models, receiving: demand, resuming: cursor, services: services, {
                $2?.consumed(M._Outputs._observation(output), from: wire.path(in: Spec.members),
                             handler: method, location: location)
                try handler(&$0, output, $1, $2)
            }, visit)
        }
    }
}
