extension Driver {
    /// Bind one physical recipient. A missing direction has zero capacity.
    /// The installed receiver includes its current process and member state.
    init(_ state: SystemMemberState, copy: Int?, inbox: (any WireMailbox)?, outbox: (any WireMailbox)?) throws {
        func mailbox<T: Sendable>(_ queue: (any WireMailbox)?) throws -> Mailbox<T> {
            guard let queue else { return Mailbox(capacity: 0) }
            guard let typed = queue as? Mailbox<T> else { throw SystemMachineError.memberMismatch }
            return typed
        }
        let subject: (any SystemMemberMachine)?
        if let copy {
            subject = state.copies.first { $0.number == copy }?.machine
        } else {
            subject = state.base
        }
        guard let subject, let receiver = try subject._systemModelForStep() as? M else {
            throw SystemMachineError.memberMismatch
        }
        try self.init(receiver: receiver, inbox: mailbox(inbox), outbox: mailbox(outbox), offers: [], tickets: [])
    }

    /// Resolve the typed head once. The receiver is the value at this occurrence,
    /// including any saved program counters. Only deliver executes the operation.
    static func visitDelivery<Receiver: SystemMemberMachine>(
        _ machine: Receiver, box: Int, inbox: Mailbox<Request>, demand: ReceiverDemand, services: ServiceCalls?,
        binding: (selected: Receiver.Action, admits: (Receiver.Action, M) -> Bool),
        reply: (M.StepReply) throws -> TransitionEffectObservation?,
        replacing: (Receiver, [TransitionEffectObservation]) -> SystemMemberStep,
        visit: SystemBoxVisitor
    ) throws where Receiver.SystemModel == M {
        var capacityRejected = false
        guard let request = inbox.pending.first else { throw SystemMachineError.memberMismatch }
        let outbox: Mailbox<Publication>
        if case .delivery(let publications?, _) = demand {
            guard let typed = publications as? Mailbox<Publication> else { throw SystemMachineError.memberMismatch }
            outbox = typed
        } else {
            // Reception ignores space. A recipient with no publication port has no physical limit either.
            outbox = Mailbox(capacity: LinkSlots.uncountable - 1)
        }
        var receiver: M
        if case .acceptance = demand, let network = machine.snapshot as? SystemSnapshot {
            receiver = try network._model(as: M.self)
        } else {
            receiver = try machine._systemModelForStep()
        }
        // Check the declaration for the bound head only. Holder-supplied values
        // need not occur in the receiver's external input enumeration.
        guard Receiver.withSuppliedIDs(binding.selected, bounded: !MemberIDPools.current.sizes.isEmpty,
                                       { binding.admits(binding.selected, receiver) }) else { return }
        let bind = try services?.binding(for: M.self)
        try bind?(&receiver, services)
        let start = Self(receiver: receiver, inbox: inbox,
                         outbox: outbox, offers: [], tickets: [])
        let assertions = _AuthoredAssertions.live ? nil : _AuthoredAssertions(sites: [])
        let capture = _TakenOutputs.recording ? Locked(_TakenOutputs.Capture()) : nil
        try _forEachAuthoredSuccessor(of: start, { driver in
            capture?.withLock { $0 = _TakenOutputs.Capture() }
            do {
                try _TakenOutputs.capture(in: capture) {
                    if let assertions {
                        try _checkingAssertions(assertions) { try driver._swiftTLAStep_deliver() }
                    } else {
                        try driver._swiftTLAStep_deliver()
                    }
                }
            } catch let refusal as Refusal {
                // Classify a refusal without consulting its human-readable
                // message. Only Driver admits or executes the operation.
                let demand = M.plan(of: request.input).toHolder
                guard demand < LinkSlots.uncountable else { throw SystemMachineError.exceededQueueBound }
                capacityRejected = capacityRejected || refusal.mailboxFull ||
                    !outbox.admits(demand, reserving: request.ticket == nil ? 0 : 1)
                throw refusal
            }
        }, said: { _ in [] }, requests: { after, effects in
            guard case .delivery(_, let omitted) = demand else { throw ReceiverDemand.Accepted.front }
            let outgoing = try effects.map { effect -> _AuthoredRequest in
                guard effect.owner.first == "receiver" else { throw SystemMachineError.memberMismatch }
                return _AuthoredRequest(owner: effect.owner.dropFirst(), callerCopy: effect.callerCopy, output: effect.output)
            }
            // The driver already wrote the FIFO. Translate only newly committed
            // publications for handler receipts and the destination lease.
            var labels: [TransitionEffectObservation] = []
            var accepted: [Publication]?
            for index in outbox.pending.count..<after.outbox.pending.count {
                let item = after.outbox.pending[index]
                switch item {
                case .event(let event):
                    let label = M._Outputs._observation(event)
                    if omitted.contains(label.baseName) {
                        if accepted == nil { accepted = Array(after.outbox.pending.prefix(index)) }
                        continue
                    }
                    labels.append(label)
                case .reply(let issued, let result):
                    guard request.ticket == issued, let answer = try reply(result) else { throw SystemMachineError.memberMismatch }
                    labels.append(answer)
                }
                accepted?.append(item)
            }
            let published = accepted.map { Mailbox(capacity: outbox.capacity, pending: $0) } ?? after.outbox
            var installed = after.receiver
            try bind?(&installed, nil)
            let next = try machine._systemStored(installed)
            let taken = capture?.withLock { log in
                log.taken.compactMap { handler -> HandlerInvocation? in
                    guard !handler.owner.isEmpty else { return nil }
                    let owner = handler.owner == "receiver" ? "" : String(handler.owner.dropFirst("receiver.".count))
                    return HandlerInvocation(owner: owner, sender: handler.sender, method: handler.method,
                                             location: handler.location, output: handler.output)
                }
            } ?? []
            func complete(_ accepted: Receiver?, routed: [TransitionEffectObservation], posts: [_WirePost]) throws {
                guard let accepted else { return try visit(.capacityRejected) }
                var step = SystemBoxStep(box: box, replacing(accepted, routed))
                step.inbox = after.inbox
                step.outbox = published
                step.published = labels
                let nested = taken.isEmpty && posts.isEmpty ? [:] : [box: TurnReceipt(
                    taken: taken, inside: nil, outputs: labels, posts: posts)]
                try visit(.step(step, nested: nested))
            }
            if outgoing.isEmpty { return try complete(next, routed: [], posts: []) }
            try next._systemAbsorbing(outgoing, complete)
        })
        if capacityRejected { try visit(.capacityRejected) }
    }
}
