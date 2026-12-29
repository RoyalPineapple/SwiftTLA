extension Driver {
    /// Resolve the typed head once. The receiver is the value at this occurrence,
    /// including any saved program counters. Only deliver executes the operation.
    static func visitDelivery<Receiver: SystemMemberMachine>(
        _ machine: Receiver, box: Int, inbox: Mailbox<Request>, room: Int,
        action: (M.StepInput) throws -> Receiver.Action,
        admits: (Receiver.Action, M) -> Bool,
        reply: (M.StepReply) throws -> TransitionEffectObservation?,
        replacing: (Receiver, [TransitionEffectObservation]) -> SystemMemberStep,
        visit: SystemBoxVisitor
    ) throws where Receiver.SystemModel == M {
        // The driver may see only the available suffix of the physical outbox.
        // Already committed publications remain in their original FIFO.
        let outbox = Mailbox<Publication>(capacity: min(room, LinkSlots.uncountable - 1))
        var capacityRejected = false
        guard let request = inbox.pending.first else { throw SystemMachineError.memberMismatch }
        let selected = try action(request.input)
        let receiver = try machine._systemModelForStep()
        // Check the declaration for the bound head only. Holder-supplied values
        // need not occur in the receiver's external input enumeration.
        guard Receiver.withSuppliedIDs(selected, bounded: !MemberIDPools.current.sizes.isEmpty,
                                       { admits(selected, receiver) }) else { return }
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
                capacityRejected = !outbox.admits(demand, reserving: request.ticket == nil ? 0 : 1)
                throw refusal
            }
        }, said: { _ in [] }, requests: { after, effects in
            var committed = after
            let outgoing = try effects.map { effect -> _AuthoredRequest in
                guard effect.owner.first == "receiver" else { throw SystemMachineError.memberMismatch }
                return _AuthoredRequest(owner: effect.owner.dropFirst(), callerCopy: effect.callerCopy, output: effect.output)
            }
            var publications: [TransitionEffectObservation] = []
            while !committed.outbox.pending.isEmpty {
                switch try committed.drain() {
                case .event(let event):
                    publications.append(M._Outputs._observation(event))
                case .reply(let issued, let result):
                    guard request.ticket == issued, let answer = try reply(result) else { throw SystemMachineError.memberMismatch }
                    publications.append(answer)
                }
            }
            let next = try machine._systemStored(committed.receiver)
            let taken = capture?.withLock { log in
                log.taken.compactMap { handler -> HandlerInvocation? in
                    guard !handler.owner.isEmpty else { return nil }
                    let owner = handler.owner == "receiver" ? "" : String(handler.owner.dropFirst("receiver.".count))
                    return HandlerInvocation(owner: owner, sender: handler.sender, method: handler.method,
                                             location: handler.location, output: handler.output)
                }
            } ?? []
            func complete(_ accepted: Receiver?, routed: [TransitionEffectObservation]) throws {
                guard let accepted else { return try visit(.capacityRejected) }
                var step = SystemBoxStep(box: box, replacing(accepted, routed + publications))
                step.inbox = committed.inbox
                let nested = taken.isEmpty ? [:] : [box: TurnReceipt(taken: taken, inside: nil, outputs: publications)]
                try visit(.step(step, nested: nested))
            }
            if outgoing.isEmpty { return try complete(next, routed: []) }
            try next._systemAbsorbing(outgoing, complete)
        })
        if capacityRejected { try visit(.capacityRejected) }
    }
}
