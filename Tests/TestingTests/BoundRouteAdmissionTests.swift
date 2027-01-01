@testable import CheckFixtures
import ModelRunSupport
@testable import SwiftTLA
import Testing

struct BoundRouteAdmissionTests {
    /// A live send would stop the process at a false assertion. Observe the same
    /// action through the checked row so the failure and its source are available.
    private func reachesSenderAssertion<M: StateMachine>(_ machine: M, _ action: M.Action) throws {
        do {
            _ = try machine.visitOccurrences(for: action) { _ in
                Issue.record("The failing action published a successor")
                return false
            }
            Issue.record("An available inbox must let the sender reach its assertion")
        } catch NativeMachineEvaluationError.assertionFailed(let place, _) {
            #expect(place.contains("BoundRouteAdmissionFixtures.swift"))
        }
    }

    @Test("An owner checks the nested physical destination before entering the callee")
    func heldRoom() throws {
        var machine = try _CheckedSubject<OwnedRoom>(configuredWith: .init())
        try machine.step(.ring)
        #expect(try !machine.isEnabled(.ring))
        try machine.step(.post)
        let waiting = machine.snapshot
        var offered = 0
        try machine.visitLive(.post, inputOnly: true) { _ in offered += 1; return true }
        #expect(offered == 0)
        #expect(machine.snapshot == waiting)
        try machine.step(._inside_hall(.deliver_self__send_sink))
        try machine.step(.ring)
        #expect(try machine._systemModelForStep().hall.$sink.member.received == 1)
        try machine.step(._inside_entry(.deliver_self__send_sink))
        try reachesSenderAssertion(machine, .post)
    }

    @Test("An owned turn reserves its sibling's one-slot inbox exactly once through the handler")
    func siblingRoom() throws {
        var machine = try _CheckedSubject<SiblingRoom>(configuredWith: .init())
        try machine.step(._inside_chime(.first))
        typealias Action = _CheckedSubject<SiblingRoom>.Action
        let full = machine.snapshot
        let blocked = Action._inside_chime(.second)
        let drain = Action._inside_entry(.deliver_self__send_sink)
        func check(_ selected: Action?, rejected: [Action], legal: [Action]) throws {
            var rejections: [Action] = []
            var steps: [Action] = []
            try machine.visitOutcomes(for: selected) { event in
                switch event {
                case .attempt(let action): #expect(action != blocked)
                case .capacityRejected(let action): rejections.append(action)
                case .step(let step): steps.append(step.action)
                }
                return true
            }
            #expect(rejections == rejected)
            #expect(steps == legal)
            #expect(machine.snapshot == full)
        }
        try check(nil, rejected: [blocked], legal: [drain])
        try check(blocked, rejected: [blocked], legal: [])
        try check(._inside_chime(.first), rejected: [], legal: [])
        try check(drain, rejected: [], legal: [drain])
        try machine.step(._inside_entry(.deliver_self__send_sink))
        #expect(try machine._systemModelForStep().entry.$sink.member.received == 1)
        try reachesSenderAssertion(machine, ._inside_chime(.second))
    }

    @Test("Direct and forwarded calls share the FIFO in the order the owner made them")
    func interleavedSenders() throws {
        var subject = try _CheckedSubject<InterleavedDeliveries>(configuredWith: .init())
        let posted = try subject.takeObserved(.post)
        #expect(posted.events.queued.map(\.receiver) == Array(repeating: "sink", count: 4))
        #expect(posted.events.queued.map(\.arguments) == [[.int(1)], [.int(2)], [.int(3)], [.int(4)]])
        for number in 1...4 {
            try subject.step(.deliver_self__send_sink)
            #expect(try subject._systemModelForStep().$sink.member.order == Array(1...number))
        }
        #expect(try subject.isIdle)
    }

    @Test("The recipient binds one physical outbox for all retained events and one inbox for every alias")
    func uniqueRecipients() throws {
        func publications<Spec: SystemSpecification>(_ subject: SystemSnapshot<Spec>, _ outputs: [TwoPosts.Output]) throws -> [String] {
            var members = subject.snapshot.members
            var leases = subject.snapshot.leases
            let routes = subject.shape(for: members).routes
            let nodes = try subject.topology([subject.snapshot], selection: [], prefix: "")
            let pair = try #require(nodes.first { $0.path == "pair" })
            try #require(routes.wires.filter { $0.sender == pair.index }.count == 1)
            let slot = try #require(routes.outbox(for: pair.index, copy: nil))
            let events = outputs.map { TwoPosts._Outputs._observation($0) }
            let requests = events.map { event in
                #expect(routes.destination(of: event, sender: pair.index, owner: Spec.members.count) == slot)
                return SystemBoxRequest(box: pair.index, made: _AuthoredRequest(output: event))
            }
            let result = try Spec.route(requests, into: &members, routes: routes, leases: &leases, includePosts: true)
            let driver = try #require(members[pair.index].driver(for: nil) as? Driver<TwoPosts>)
            let queued = try driver.outbox.pending.indices.map {
                try routes.wires[slot].read(driver.outbox, $0, leases).baseName
            }
            #expect(result.outputs.isEmpty)
            #expect(result.posts.map(\.request.baseName) == queued)
            #expect(pair.visible(events).map(\.baseName) == queued)
            return queued
        }
        // The last ignored event reaches a full driver without using a slot.
        let one = try publications(_CheckedSubject<SelectOne>(configuredWith: .init()), [.notice, .changed, .notice])
        let both = try publications(_CheckedSubject<SelectBoth>(configuredWith: .init()), [.notice, .changed])
        #expect(one == ["changed"])
        #expect(both == ["notice", "changed"])

        func forwarded<Spec: SystemSpecification>(_ subject: SystemSnapshot<Spec>) throws -> [String] {
            try SystemSnapshot<Spec>.validateRoutes(Spec._links)
            let routes = subject.shape(for: subject.snapshot.members).routes
            let sender = try #require(Spec.members.firstIndex { $0.role == "board" })
            return try [RoomSwitchboard._swiftTLALink_left, RoomSwitchboard._swiftTLALink_right].map { port in
                let binding = try #require(routes.binding(from: sender, to: port))
                let call = try RoomSink._systemFormalCall(for: .accept)
                let request = TransitionEffectObservation.door(RoomSink.Action.accept, to: binding.destination, call: call)
                let owner = Spec.members.count
                let slot = try #require(routes.destination(of: request, sender: owner, owner: owner))
                try #require(routes.wires.indices.contains(slot))
                return Spec.members[routes.wires[slot].linkedMember].role
            }
        }
        #expect(try forwarded(_CheckedSubject<RoomHall>(configuredWith: .init())) == ["sink", "sink"])
        #expect(try forwarded(_CheckedSubject<RoomSplitHall>(configuredWith: .init())) == ["first", "second"])
    }

    @Test("The recipient reserves only retained publications while preserving their FIFO order")
    func roomForVisibleEvents() throws {
        var one = try _CheckedSubject<SelectOne>(configuredWith: .init())
        try one.step(._inside_self(.first))
        try one.step(.deliver_self__send_pair)
        #expect(one.snapshot.queues.flatMap(\.pending).map(\.baseName) == ["changed"])
        try one.step(._inside_self(.second))
        #expect(try !one.isEnabled(.deliver_self__send_pair))
        try one.step(.deliver_pair_outputs)
        try one.step(.deliver_self__send_pair)
        try one.step(.deliver_pair_outputs)
        #expect(try one._systemModelForStep().count == 2)

        var both = try _CheckedSubject<SelectBoth>(configuredWith: .init())
        try both.step(._inside_self(.first))
        try both.step(.deliver_self__send_pair)
        #expect(both.snapshot.queues.flatMap(\.pending).map(\.baseName) == ["notice", "changed"])
        try both.step(._inside_self(.second))
        try both.step(.deliver_pair_outputs)
        #expect(try both._systemModelForStep().count == 10)
        let remaining = try #require(both.snapshot.physicalQueues.compactMap {
            $0 as? Mailbox<Driver<TwoPosts>.Publication>
        }.first)
        try #require(remaining.pending.count == 1)
        guard case .event(.changed) = remaining.pending[0] else {
            Issue.record("Draining the notice must leave the change as the next physical event")
            return
        }
        let afterNotice = both.snapshot
        #expect(try !both.isEnabled(.deliver_self__send_pair))
        #expect(both.snapshot == afterNotice)
        try both.step(.deliver_pair_outputs)
        try both.step(.deliver_self__send_pair)
        try both.step(.deliver_pair_outputs)
        try both.step(.deliver_pair_outputs)
        #expect(try both._systemModelForStep().count == 22)
    }

    @Test("Only the operation at the head must fit in the receiver's outbox")
    func roomByOperation() throws {
        func check<S: SystemSpecification>(_ start: SystemSnapshot<S>, post: S.Action, receive: S.Action,
                                           drain: S.Action, heard: KeyPath<S.Model, Int>) throws {
            var machine = start
            try machine.step(post)
            try machine.step(receive)
            #expect(try machine.isEnabled(receive))
            let silent = try machine.takeObserved(receive)
            #expect(silent.events.queued.isEmpty)
            #expect(try machine._systemModelForStep()[keyPath: heard] == 0)
            let full = machine.snapshot
            #expect(try !machine.isEnabled(receive))
            #expect(machine.snapshot == full)
            try machine.step(drain)
            #expect(try machine._systemModelForStep()[keyPath: heard] == 1)
            try machine.step(receive)
            try machine.step(drain)
            #expect(try machine._systemModelForStep()[keyPath: heard] == 2)
            #expect(try machine.isIdle)
        }
        try check(_CheckedSubject<FilteredRoomBell>(configuredWith: .init()), post: .post, receive: .deliver_self__send_bell,
                  drain: .deliver_bell_outputs, heard: \.heard)
        try check(_CheckedSubject<UnfilteredRoomBell>(configuredWith: .init()), post: .post, receive: .deliver_self__send_bell,
                  drain: .deliver_bell_outputs, heard: \.heard)
    }

    @Test("A filtered delivery preserves the preceding event and its caller's directed reply")
    func filteredReplies() throws {
        var machine = try _CheckedSubject<FilteredBatch>(configuredWith: .init())
        try machine.step(._inside_left(._inside_self(.takeOfDesk)))
        try machine.step(._inside_right(._inside_self(.takeOfDesk)))
        try machine.step(.deliver_self__send_desk)
        var recorded = machine
        try machine.step(.deliver_self__send_desk)
        let turn = try recorded.takeObserved(.deliver_self__send_desk)
        #expect(recorded.snapshot == machine.snapshot)
        #expect(turn.events.queued.map(\.effect) == ["issued", "_return_take"])
        let queue = try #require(machine.snapshot.physicalQueues.compactMap {
            $0 as? Mailbox<Driver<FilteredDesk>.Publication>
        }.first)
        try #require(queue.capacity == 4 && queue.pending.count == 4)
        guard case .event(.issued(1)) = queue.pending[0],
              case .reply(let first, .take(1)) = queue.pending[1],
              case .event(.issued(2)) = queue.pending[2],
              case .reply(let second, .take(2)) = queue.pending[3] else {
            Issue.record("Each retained event must be followed by its own reply")
            return
        }
        #expect(first != second)
        for _ in 0..<4 { try machine.step(.deliver_desk_outputs) }
        let completed = try #require(try machine.steps().first?.successor.steps().first?.successor)
        let owner = try completed._systemModelForStep()
        #expect(owner.issued == [1, 2])
        #expect(owner.left.number == 1 && owner.right.number == 2)
    }

    @Test("A queued quiet call waits for room in the receiver's own linked inbox")
    func roomInsideReceiver() throws {
        var machine = try _CheckedSubject<RoomAtDelivery>(configuredWith: .init())
        try machine.step(.submit)
        try machine.step(.deliver_self__send_relay)
        try machine.step(.submit)
        let full = machine.snapshot
        #expect(full.queues.map(\.pending.count) == [1])
        #expect(try !machine.isEnabled(.deliver_self__send_relay))
        #expect(try machine.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: 3).isEmpty)
        #expect(machine.snapshot == full)
        try machine.step(._inside_relay(.deliver_self__send_sink))
        try machine.step(.deliver_self__send_relay)
        #expect(machine.snapshot.queues.flatMap(\.pending).isEmpty)
        #expect(try !machine.isEnabled(._inside_relay(.deliver_self__send_sink)))
        let owner = try machine._systemModel()
        #expect(owner.$relay.member.$sink.member.received == 1)
    }

    @Test("Full nested links stop a queued delivery before its receiver assertion")
    func roomBeforeDelivery() throws {
        var machine = try _CheckedSubject<AssertAtDelivery>(configuredWith: .init())
        try machine.step(.submit)
        try machine.step(.deliver_self__send_relay)
        try machine.step(.submit)
        let full = machine.snapshot
        let enabled = try machine.isEnabled(.deliver_self__send_relay)
        #expect(!enabled)
        #expect(machine.snapshot == full)
        try machine.step(._inside_relay(.deliver_self__send_sink))
        // There is room now. Probing a deferred delivery even to count the
        // roster would hit the receiver assertion before the next run.
        var order = _TurnOrder()
        try order.execution.begin(inDomain: true)
        let run = MachineRun<_CheckedSubject<AssertAtDelivery>>()
        let waiting = try run.take(machine, schedule: &order, actorAdmission: true)
        #expect(waiting == nil && order.execution.committed == 0)
        try reachesSenderAssertion(machine, .deliver_self__send_relay)
    }

    @Test("Only the loud call waits for the handler's room, because the quiet call's case sends nothing")
    func wholeHandler() throws {
        typealias Machine = _CheckedSubject<RoomDoor>
        var door = try Machine(configuredWith: .init())
        #expect(RoomDoor._SwiftTLASystem._sends(.ring) == LinkSlots([0, 0, 0]))
        #expect(RoomDoor._SwiftTLASystem._sends(.warn) == LinkSlots([0, 2, 1]))

        try door.step(.warn)
        #expect(door.snapshot.queues.map(\.pending.count) == [2, 1])
        let waiting = door.snapshot
        #expect(try !door.isEnabled(.warn))
        var offered = 0
        try door.visitLive(.warn, inputOnly: true) { _ in offered += 1; return true }
        #expect(offered == 0)
        #expect(throws: GeneratedMachineError.self) { try door.step(.warn) }
        #expect(door.snapshot == waiting)

        // The quiet output's case sends nothing, so a full first inbox doesn't hold the ring back.
        var accepted = 0
        try door.visitLive(.ring, inputOnly: true) { _ in accepted += 1; return true }
        #expect(accepted == 1)
        try door.step(.ring)
        #expect(door.snapshot == waiting)

        try door.step(.deliver_self__send_first)
        #expect(door.snapshot.queues.map(\.pending.count) == [1, 1])
        try door.step(.warn)
        #expect(door.snapshot.queues.map(\.pending.count) == [3, 2])

        // Fill only the second inbox, leaving room for two in the first.
        for _ in 0..<3 { try door.step(.deliver_self__send_first) }
        try door.step(.warn)
        try door.step(.deliver_self__send_first)
        let full = door.snapshot
        #expect(full.queues.map(\.pending.count) == [1, 3])
        #expect(try !door.isEnabled(.warn))
        var blocked = 0
        try door.visitLive(.warn, inputOnly: true) { _ in blocked += 1; return true }
        #expect(blocked == 0)
        #expect(try door.isEnabled(.ring))
        #expect(door.snapshot == full)
        try door.step(.deliver_self__send_second)
        #expect(try door.isEnabled(.warn))
        try door.step(.warn)
        #expect(door.snapshot.queues.map(\.pending.count) == [3, 3])
    }

    @Test("Binding both ports to one inbox merges alternatives before reserving room")
    func sameDestination() throws {
        #expect(RoomHall._SwiftTLASystem._sends(.ring) == LinkSlots([0, 2]))
        var hall = try _CheckedSubject<RoomHall>(configuredWith: .init())
        try hall.step(.ring)
        let waiting = hall.snapshot
        #expect(waiting.queues.map(\.pending.count) == [2])
        #expect(try !hall.isEnabled(.ring))
        var offered = 0
        try hall.visitLive(.ring, inputOnly: true) { _ in offered += 1; return true }
        #expect(offered == 0)
        #expect(throws: GeneratedMachineError.self) { try hall.step(.ring) }
        #expect(hall.snapshot == waiting)

        try hall.step(.deliver_self__send_sink)
        #expect(hall.snapshot.queues.map(\.pending.count) == [1])
        #expect(try hall.isEnabled(.ring))
        var admitted: _CheckedSubject<RoomHall>?
        try hall.visitLive(.ring, inputOnly: true) { step in
            try #require(admitted == nil)
            admitted = step.successor
            return true
        }
        let exact = try #require(admitted)
        try hall.step(.ring)
        #expect(hall.snapshot == exact.snapshot)
        #expect(hall.snapshot.queues.map(\.pending.count) == [3])
    }

    @Test("With distinct bindings the quiet call actually sends twice to the first port")
    func separateDestinations() throws {
        let input = _CheckedSubject<RoomSwitchboard>.Action.ring
        // The ring says only `quiet`, so the `loud` case's send to the second port is never reserved.
        #expect(RoomSwitchboard._sends(input) == LinkSlots([0, 2, 0]))
        #expect(RoomSplitHall._SwiftTLASystem._sends(.ring) == LinkSlots([0, 2, 0]))
        var hall = try _CheckedSubject<RoomSplitHall>(configuredWith: .init())
        try hall.step(.ring)
        #expect(hall.snapshot.queues.map(\.pending.count) == [2, 0])
        #expect(try !hall.isEnabled(.ring))
        try hall.step(.deliver_self__send_first)
        #expect(try hall.isEnabled(.ring))
        try hall.step(.ring)
        #expect(hall.snapshot.queues.map(\.pending.count) == [3, 0])
    }

    @Test("Room is checked before invoking the sender, even when the sender would fail")
    func roomBeforeCall() throws {
        var machine = try _CheckedSubject<RoomBeforeCall>(configuredWith: .init())
        try machine.step(.post)
        let full = machine.snapshot
        #expect(full.queues.map(\.pending.count) == [1])
        let enabled = try machine.isEnabled(.post)
        let inputs = try machine.enabledActions()
        var offered = 0
        try machine.visitLive(.post, inputOnly: true) { _ in offered += 1; return true }
        #expect(!enabled)
        #expect(inputs.isEmpty)
        #expect(offered == 0)
        #expect(machine.snapshot == full)
        try machine.step(.deliver_self__send_sink)
        try reachesSenderAssertion(machine, .post)
    }

    @Test("A full copy stops the authored action at the addressed send")
    func roomAtCopy() throws {
        typealias Machine = _CheckedSubject<RoomAtCopy>
        let first = MemberID<RoomSink>(number: 1)
        let second = MemberID<RoomSink>(number: 2)
        var machine = try #require(try Machine.initialMachines(copies: ["sinks": 2]).first)
        try machine.step(.add(id: first))
        try machine.step(.add(id: second))
        try machine.step(.post(id: first))
        let waiting = machine.snapshot
        #expect(waiting.queues.map(\.pending.count) == [1, 0])
        let enabled = try machine.isEnabled(.post(id: first))
        var offered = 0
        try machine.visitLive(.post(id: first), inputOnly: true) { _ in offered += 1; return true }
        #expect(!enabled)
        #expect(offered == 0)
        #expect(machine.snapshot == waiting)
        try reachesSenderAssertion(machine, .post(id: second))
        #expect(machine.snapshot == waiting)
        try machine.step(.deliver_self__send_sinks(first))
        #expect(machine.snapshot.queues.map(\.pending.count) == [0, 0])
        try reachesSenderAssertion(machine, .post(id: first))
    }

    @Test("Equal FIFO states preserve both physical send orders, including duplicate sends")
    func postsInBindingOrder() throws {
        let start = try _CheckedSubject<OrderedPosts>(configuredWith: .init())
        let row = try start.observedTurns()
        try #require(row.count == 2)
        #expect(row[0].machine.snapshot == row[1].machine.snapshot)
        let initial = try #require(try start._recordedTurn(nil, from: nil, to: start.snapshot))
        let turns = try row.map { occurrence in
            try #require(try start._recordedTurn(occurrence.action, from: start.snapshot,
                                                 to: occurrence.machine.snapshot, receipt: occurrence.receipt))
        }
        #expect(turns.map { $0.choice?.taken } == [[0], [1]])
        #expect(turns.map { $0.events.queued.map(\.receiver) } == [
            ["second", "first", "first"], ["first", "second", "first"]
        ])
        let authenticated = try _CheckedSubject<OrderedPosts>.replayStart(in: [start], matching: initial)
        for turn in turns {
            #expect(turn.reply?.arguments == [.bool(true)])
            #expect(turn.events.pending.map(\.receiver) == ["first", "first", "second"])
            var subject = authenticated
            try subject.replay(afterStart: [turn])
            try subject.validateFinding(.noPost, after: 1)
            #expect(subject.snapshot == row[0].machine.snapshot)
        }
        func reject(_ wrong: RecordedTurn) throws {
            var subject = authenticated
            do {
                try subject.replay(afterStart: [wrong])
                Issue.record("Replay accepted the right destination with the wrong turn")
            } catch CounterexampleReplayError.turnMismatch(let step) {
                #expect(step == 1)
                #expect(subject.snapshot == start.snapshot)
            }
        }
        var missing = turns[1]
        missing.choice = nil
        try reject(missing)

        var wrong = turns[0]
        wrong.choice = turns[1].choice
        try reject(wrong)
        wrong = turns[0]
        wrong.reply = nil
        try reject(wrong)
    }

    @Test("The graph confirmer independently checks the actual send order")
    func confirmPhysicalOrder() throws {
        let start = try _CheckedSubject<OrderedPosts>(configuredWith: .init())
        var recorded: TurnReceipt?
        var forged: TurnReceipt?
        var target: _CheckedSubject<OrderedPosts>?
        try start.visitOutcomes(for: .post) { event in
            guard case .step(let step) = event else { return true }
            let receipt = try #require(step.receipt)
            recorded = receipt
            target = step.successor.snapshot
            forged = TurnReceipt(taken: receipt.taken, nested: receipt.nested, inside: receipt.inside,
                                 outputs: receipt.outputs, posts: receipt.posts.reversed(), reply: receipt.reply,
                                 choice: receipt.choice)
            return false
        }
        let first = try #require(recorded)
        let swapped = try #require(forged)
        let end = try #require(target)
        let choice = ChoiceReceipt(slot: 1, visit: 1, ordinal: 1, script: try #require(first.choice))
        #expect(swapped.choice == first.choice)
        var replay = try ConcreteReplay(start)
        let rejected = try replay.confirm(from: start.snapshot, action: .post, target: end, ordinal: 1,
                                          choice: choice, at: (1, 1), receipt: swapped)
        #expect(!rejected)
        let accepted = try replay.confirm(from: start.snapshot, action: .post, target: end, ordinal: 1,
                                          choice: choice, at: (1, 1), receipt: first)
        #expect(accepted)
    }
}

extension BoundRouteAdmissionTests {
    @Test("An empty family binds the sender type without running a future copy's initializer")
    func emptyFamilyStart() throws {
        let starts = try _CheckedSubject<EmptySenderFamily>.initialMachines(copies: ["senders": 1])
        let first = try #require(starts.first)
        #expect(starts.count == 1)
        #expect(first.copyBounds == ["senders": 1])
        #expect(try first._systemModelForStep().$senders[MemberID<MissingSender>(number: 1)] == nil)
        let links = try first.topology([first.snapshot], selection: [], prefix: "")
        let family = try #require(links.first { $0.path == "senders" })
        #expect(family.starts.isEmpty)
        let fields = try first.formalProjection(of: first.snapshot).entries
        #expect(fields.first { $0.token.description == "sendersSelfValue" }?.value == .function([:]))
        #expect(Set(fields.map(\.token.description)) == Set(_CheckedSubject<EmptySenderFamily>._formalFieldNames))
        #expect(throws: ModelCompositionError.unresolvedLink("MissingSender")) {
            try _CheckedSubject<MissingSender>.initialMachines()
        }
    }

    @Test("An absent receiver contributes a vacuous state claim without binding an invented instance")
    func emptyFamilyClaim() throws {
        typealias Family = _CheckedSubject<EmptySenderFamily>
        let first = try #require(try Family.initialMachines(copies: ["senders": 1]).first)
        let selected: Set<Family.Property> = [.senders(.nonnegative)]
        #expect(selected.isSubset(of: Family.invariantProperties))
        #expect(try first._temporalBindings(checking: selected).isEmpty)
        #expect(try first.violatedInvariants(checking: selected, atLevel: 0).isEmpty)
    }

    @Test("Each potential sender has its own process promise before insertion")
    func emptyFamilyFairness() throws {
        typealias Family = _CheckedSubject<EmptySenderFamily>
        let first = try #require(try Family.initialMachines(copies: ["senders": 2]).first)
        let conditions = try first.fairnessConditions()
        for number in 1...2 {
            let id = MemberID<MissingSender>(number: number)
            let other = MemberID<MissingSender>(number: 3 - number)
            let own = conditions.filter { $0.name.hasPrefix("senders[\(id)].") }
            #expect(own.map(\.name) == ["senders[\(id)].self.Next", "senders[\(id)].self.finish"])
            #expect(own.allSatisfy { $0.matches(._inside_senders(id, ._inside_self(.finish))) })
            #expect(own.allSatisfy { !$0.matches(._inside_senders(other, ._inside_self(.finish))) })
        }
    }

    #if os(macOS) || os(Linux)
    @Test("Adding the first caller still evaluates its invalid default")
    func firstSenderRunsItsInitializer() async {
        expectTrap(.index, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try _CheckedSubject<EmptySenderFamily>(configuredWith: .init())
            let id = MemberID<MissingSender>(number: 1)
            try atTrap { try machine.step(.add(id: id)) }
        })
    }
    #endif
}
