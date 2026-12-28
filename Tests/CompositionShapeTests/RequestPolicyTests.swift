@_spi(Checking) @testable import SwiftTLA
import Testing

/// The two switches use the existing visitor and generated receiving operation.
/// Outside calls always enter through the ordinary domain check.
struct RequestPolicyTests {
    enum Mode: String, CaseIterable, Sendable {
        case both = "11", priority = "10", admission = "01", neither = "00"

        var waits: Bool { self == .both || self == .priority }
        var filters: Bool { self == .both || self == .admission }
    }

    private typealias Machine = PendingSettlement.Machine

    // A directed request has already been offered a slot. Stop the regular
    // input visitor at that physical attempt and call the generated receiving
    // operation once with the selected admission rule. A busy source may never
    // offer the slot, which differs from a refusal by the receiver.
    private func receive(_ input: Machine.Action, on source: PendingSettlement, using mode: Mode) throws -> Int? {
        let machine = try Machine.makeMachine()._systemStored(source)
        var recorded: Int?
        try machine.visitOwned(source, selected: input, quiet: mode.waits, supplied: true) { event in
            guard case .attempt(let action) = event else { return true }
            var receiver = source
            if receiver._apply(action, admitted: !mode.filters) {
                recorded = receiver.observed
            } else {
                #expect(receiver.observed == source.observed)
                recorded = 0
            }
            return false
        }
        return recorded
    }

    @Test(arguments: Mode.allCases, [false, true])
    func reservation(_ mode: Mode, room: Bool) throws {
        var before = PendingSettlement()
        if room { before.makeRoom() }
        let machine = try Machine.makeMachine()._systemStored(before)
        let take = Machine.Action.take
        let settle = Machine.Action._inside_search(.finish)
        let valid = Machine.Action.record(item: 2)
        var actions: [Machine.Action] = []
        try machine.visitOwned(before, selected: nil, quiet: mode.waits) { event in
            if case .step(let step) = event {
                actions.append(step.action)
                if step.action == settle {
                    let settled = try step.successor._systemModelForStep()
                    #expect(!settled.search.pending && settled.stock == 0 && settled.grants == 1)
                    #expect(try !step.successor.isEnabled(.take))
                }
            }
            return true
        }

        // Pin order as well as eligibility. A refused turn does not hold a request.
        let posted = actions.filter { $0 == take || $0 == settle }
        let expected: [Machine.Action] = room ? (mode.waits ? [settle] : [take, settle]) : [take]
        #expect(posted == expected)
        let outside = Machine.Action.record(item: 5)
        #expect(actions.contains(valid) == !(room && mode.waits))
        #expect(!actions.contains(.record(item: 3)) && !actions.contains(outside))
        var accepted = false
        try machine.visitOwned(before, selected: outside, quiet: mode.waits, supplied: true) { event in
            if case .step = event { accepted = true }
            return true
        }
        #expect(!accepted)
        var external = before
        let entered = external._apply(outside)
        #expect(!entered && external.observed == 0)

        let internalFive = try receive(outside, on: before, using: mode)
        let internalTwo = try receive(valid, on: before, using: mode)
        let guarded = try receive(.record(item: 3), on: before, using: mode)
        if room && mode.waits {
            #expect(internalTwo == nil && guarded == nil && internalFive == nil)
        } else {
            #expect(internalTwo == 2 && guarded == 0)
            #expect(internalFive == (mode.filters ? 0 : 5))
        }

        // The first double promise is already a finite witness. No later drain
        // or chosen completion can erase it.
        let grant = actions.contains(take)
        if grant {
            let committed = before._apply(take)
            #expect(committed && before.grants == 2 && before.stock == 1)
        } else {
            #expect(before.grants == 1 && before.stock == 1)
        }
        let delivered = internalFive == 5
        switch (mode, room) {
        case (.both, true), (.priority, true): #expect(!grant && !delivered)
        case (.both, false), (.admission, _): #expect(grant && !delivered)
        case (.priority, false), (.neither, _): #expect(grant && delivered)
        }
    }

    @Test func reservedReturnHasItsOwnSlot() throws {
        typealias Holder = WaitingWithRoom
        let machine = try Holder.Machine.makeMachine()
        var caller = try machine._liveState
        let site = try #require(caller._turnList.first { !Holder._holdsActions($0) })
        let started = caller._take(site)
        try #require(started)
        let sent = caller._said
        try #require(sent.count == 1)
        guard case ._ask_svc(.ask, let address) = sent[0] else {
            Issue.record("Expected the process's addressed request")
            return
        }
        caller._said = []
        caller.makeRoom()
        let child = try #require(caller._turnList.first { Holder._holdsActions($0) })
        var probe = caller
        let moved = probe._take(child)
        try #require(moved && probe.settled && !caller.settled)
        let result = try _linkedResult(true, operation: address.operation)
        let answer = try #require(Holder._linkedAnswered(result, to: address))
        #expect(Holder._isRequest(._action(.makeRoom)))
        #expect(!Holder._isRequest(answer))
        let accepted = caller._apply(answer)
        try #require(accepted)
        #expect(!caller.settled && caller.search.pending)
        let stale = caller._apply(answer)
        #expect(!stale)
        let finish = try #require(caller._turnList.first { !Holder._holdsActions($0) && $0 != site })
        let resumed = caller._take(finish)
        #expect(resumed && caller.returned && !caller.settled)
    }
}
