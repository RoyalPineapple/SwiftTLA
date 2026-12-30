/// Erasure is limited to the heterogeneous member list. The delivery
/// binding opens the driver's concrete type before taking its head.
protocol PhysicalDriver: Sendable {
    var queues: DriverQueues { get }
    func replacingReceiver(_ subject: any SystemMemberMachine) throws -> any PhysicalDriver
}

struct DriverQueues: Sendable {
    var inbox: (any WireMailbox)?
    var outbox: (any WireMailbox)?
}

extension Driver: PhysicalDriver {
    var queues: DriverQueues { .init(inbox: inbox, outbox: outbox) }

    /// Read the stored subject without evaluating idle or any other claim.
    private static func stored(_ machine: some SystemMemberMachine) throws -> M {
        let model = try machine._systemModelForStep()
        guard let receiver = model as? M else {
            throw ModelCompositionError.typeMismatch("driver receiver", M.self, type(of: model))
        }
        return receiver
    }

    static func install(_ subject: any SystemMemberMachine, inbox: Int, outbox: Int) throws -> any PhysicalDriver {
        try Self(receiver: Self.stored(subject), inbox: .init(capacity: inbox), outbox: .init(capacity: outbox),
                 offers: [], tickets: [])
    }

    private func binding(_ subject: M, plan: PublicationPlan) -> Self {
        Self(receiver: subject, inbox: inbox, outbox: outbox, offers: offers,
             tickets: tickets, closed: closed, publicationPlan: plan)
    }

    func replacingReceiver(_ subject: any SystemMemberMachine) throws -> any PhysicalDriver {
        try binding(Self.stored(subject), plan: .all)
    }

    /// The process already reserved its whole batch. Feed this occurrence to the
    /// same receiver handler as delivery and report only a physical enqueue.
    func publishing(_ event: M.Output, dropping dropped: Set<Int>) -> Self? {
        var next = dropped.isEmpty ? self : binding(receiver, plan: .retained(dropping: dropped, count: 1))
        next._swiftTLAWith_receiver(choices: nil, assertions: nil) { $0._swiftTLAOutputs._said.append(event) }
        guard next.outbox.pending.count != outbox.pending.count else { return nil }
        return dropped.isEmpty ? next : next.binding(next.receiver, plan: .all)
    }

    /// Bind one physical recipient. A missing direction has zero capacity.
    /// The installed receiver includes its current process and member state.
    init(_ subject: any SystemMemberMachine, inbox: (any WireMailbox)?, outbox: (any WireMailbox)?) throws {
        func mailbox<T: Sendable>(_ queue: (any WireMailbox)?) throws -> Mailbox<T> {
            guard let queue else { return Mailbox(capacity: 0) }
            guard let typed = queue as? Mailbox<T> else {
                throw ModelCompositionError.typeMismatch("driver mailbox", Mailbox<T>.self, type(of: queue))
            }
            return typed
        }
        try self.init(receiver: Self.stored(subject), inbox: mailbox(inbox), outbox: mailbox(outbox), offers: [], tickets: [])
    }

    /// Resolve the typed head once. The receiver is the value at this occurrence,
    /// including any saved program counters. Only deliver executes the operation.
    func visitDelivery<Receiver: SystemMemberMachine>(
        _ machine: Receiver, box: Int, demand: ReceiverDemand, resuming cursor: _AuthoredCursor? = nil, services: ServiceCalls?,
        action: (M.StepInput) throws -> Receiver.Action,
        returnPath: (endpoint: () throws -> Int, leases: LinkedLeases),
        reply: (M.StepReply, String?, Bool) throws -> TransitionEffectObservation?,
        replacing: (Receiver, [TransitionEffectObservation]) -> SystemMemberStep,
        visit: SystemBoxVisitor
    ) throws where Receiver.SystemModel == M {
        guard let request = inbox.pending.first else { throw ModelCompositionError.emptyMailbox(member: box, output: false) }
        let selected = try action(request.input)
        let route = try request.ticket.map { try returnPath.leases.request(at: returnPath.endpoint(), ticket: $0) }
        let plan: PublicationPlan
        switch demand {
        case .delivery: plan = .all
        case .retained(let dropped, let count): plan = .retained(dropping: dropped, count: count)
        case .acceptance, .unpublished: plan = .discard
        }
        switch demand {
        case .acceptance: break
        case .delivery, .retained, .unpublished:
            guard try machine._hasDeliveryRoom(selected) else { return try visit(.capacityRejected(nil)) }
        }
        // The driver already owns the receiver at this occurrence. The member
        // above supplies only the capacity of links nested in that receiver.
        var receiver = self.receiver
        let bind = try services?.binding(for: M.self)
        try bind?(&receiver, services)
        let start = binding(receiver, plan: plan)
        try _forEachAuthoredSuccessor(of: start, events: visit, receiving: demand, resuming: cursor, { driver, choices, assertions in
            try driver._swiftTLAStep_deliver(_swiftTLAChoices: choices, _swiftTLAAssertions: assertions)
        }, said: { _ in [] }, requests: { after, effects, choices, handlers in
            try demand.accepted()
            let outgoing = try effects.map { effect -> _AuthoredRequest in
                guard effect.owner.first == Self._swiftTLAMember_receiver else {
                    throw ModelCompositionError.invalidSender(expected: Self._swiftTLAMember_receiver, actual: effect.owner.first)
                }
                return _AuthoredRequest(owner: effect.owner.dropFirst(), callerCopy: effect.callerCopy, output: effect.output)
            }
            // The driver has written this exact suffix. A directed result follows
            // all events and transfers its saved route even without a receipt.
            var additions = after.outbox.pending.dropFirst(outbox.pending.count)
            let answer = try route.map { call, address -> (leases: LinkedLeases, label: TransitionEffectObservation?) in
                guard case .reply(let ticket, let value)? = additions.popLast(), ticket == request.ticket else {
                    throw ModelCompositionError.invalidLease(endpoint: call.address.endpoint, ticket: call.address.ticket,
                                                          problem: .noMatchingCompletion)
                }
                // Validate the case against the reserved operation even when no
                // observer needs to see the payload or the caller's address.
                var result = try reply(value, address.operation, handlers != nil)
                result?.address = address
                result?.lease = call
                var next = returnPath.leases
                try next.complete(call, at: address)
                return (next, result)
            }
            var labels: [TransitionEffectObservation] = []
            if handlers != nil {
                for publication in additions {
                    guard case .event(let event) = publication else { throw ModelCompositionError.unexpectedReply(member: box) }
                    labels.append(M._Outputs._observation(event))
                }
                if let label = answer?.label { labels.append(label) }
            }
            var installed = after.receiver
            try bind?(&installed, nil)
            let next = try machine._systemStored(installed)
            let taken = handlers?.compactMap { handler -> HandlerInvocation? in
                guard !handler.owner.isEmpty else { return nil }
                let owner = handler.owner == "receiver" ? "" : String(handler.owner.dropFirst("receiver.".count))
                return HandlerInvocation(owner: owner, sender: handler.sender, method: handler.method,
                                         location: handler.location, output: handler.output)
            } ?? []
            let accepted: Receiver
            let routed: [TransitionEffectObservation]
            let posts: [_WirePost]
            if outgoing.isEmpty {
                (accepted, routed, posts) = (next, [], [])
            } else {
                guard let owner = next as? any LinkedProvider else { throw ModelCompositionError.requestInsideWiredMember }
                let result = try owner.posting(outgoing, includePosts: handlers != nil)
                guard let subject = result.member as? Receiver else {
                    throw ModelCompositionError.typeMismatch("routed member \(box)", Receiver.self, type(of: result.member))
                }
                (accepted, routed, posts) = (subject, result.outputs, result.posts)
            }
            var step = SystemBoxStep(box: box, replacing(accepted, routed))
            step.choices = choices
            step.driver = try after.replacingReceiver(accepted)
            step.published = labels
            step.acknowledged = answer?.leases
            let nested = taken.isEmpty && posts.isEmpty ? [:] : [box: TurnReceipt(
                taken: taken, inside: nil, outputs: labels, posts: posts, choice: choices.recorded())]
            try visit(.step(step, nested: nested))
        })
    }
}
