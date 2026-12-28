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

    @Test(arguments: Mode.allCases, [false, true])
    func reservation(_ mode: Mode, room: Bool) throws {
        var before = PendingSettlement()
        if room { before.makeRoom() }
        let machine = try Machine.makeMachine()._systemStored(before)
        let take = Machine.Action.take
        let settle = Machine.Action._inside_search(.finish)
        let roster = Machine.Action.record(item: 2)
        var actions: [Machine.Action] = []
        try machine.visitOwned(before, selected: nil, quiet: mode.waits) { event in
            if case .step(let step) = event { actions.append(step.action) }
            return true
        }

        // Pin order as well as eligibility. A refused turn does not hold a request.
        let posted = actions.filter { $0 == take || $0 == settle }
        let expected: [Machine.Action] = room ? (mode.waits ? [settle] : [take, settle]) : [take]
        #expect(posted == expected)
        let outside = Machine.Action.record(item: 5)
        var accepted = false
        try machine.visitOwned(before, selected: outside, quiet: mode.waits, supplied: true) { event in
            if case .step = event { accepted = true }
            return true
        }
        #expect(!accepted)
        var external = before
        let entered = external._apply(outside)
        #expect(!entered && external.observed == 0)

        // Probe the same payload at the actual receiving boundary. The receiver's
        // authored refusal still applies when the internal domain is lifted.
        var receiver = before
        let received = receiver._apply(outside, admitted: !mode.filters)
        #expect(received == !mode.filters)
        #expect(receiver.observed == (mode.filters ? 0 : 5))
        var refused = before
        let declined = refused._apply(.record(item: 3), admitted: !mode.filters)
        #expect(!declined && refused.observed == 0)

        // The first double promise is already a finite witness. No later drain
        // or chosen completion can erase it.
        let grant = actions.contains(take)
        if grant {
            let committed = before._apply(take)
            #expect(committed && before.grants == 2 && before.stock == 1)
        } else {
            #expect(before.grants == 1 && before.stock == 1)
        }
        let internalFive = actions.contains(roster) && received
        switch (mode, room) {
        case (.both, true), (.priority, true): #expect(!grant && !internalFive)
        case (.both, false), (.admission, _): #expect(grant && !internalFive)
        case (.priority, false), (.neither, _): #expect(grant && internalFive)
        }
    }
}
