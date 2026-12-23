import SwiftTLA
import Testing
@testable import TicketBooking

struct TicketOfficePolicyTests {
    @Test("The booking check reports the selected reservation policy", arguments: [false, true])
    func reservationPolicy(reserveFirst: Bool) async throws {
        let configuration = TicketOffice.Configuration(reserveFirst: reserveFirst)
        let start = try TicketOffice.Machine.makeMachine(configuration: configuration)
        let report = try TicketOfficeDemo.check(configuration: configuration)
        let selection = SeatPolicyEvidence(report: report, reserveFirst: reserveFirst)
        try #require(selection.matchesPolicy())
        #expect(report.coverage.context.startingSelection == .currentSnapshot)
        #expect(report.coverage.searchIdentity == .fullSnapshot)
        #expect(report.coverage.startingCandidates == 1)
        #expect(report.coverage.maximumStates == 32)

        switch report.outcome {
        case .counterexample(let witness):
            #expect(witness.violations == [.invariant(.oneSeat)])
            let transitions = witness.transitions
            #expect(transitions.count == 4)
            #expect(transitions.initialSnapshot == start.snapshot)
            let final = try #require(transitions.last?.after)
            let replay = try witness.replay(from: start)
            #expect(replay.dispatch == .publicSend)
            #expect(replay.machine.snapshot == final)
            #expect(replay.machine.state.booked == [1, 2])
            #expect(replay.machine.state.pending.isEmpty)

            let office = try await TicketOffice.Machine.Actor(configuration: configuration)
            for step in transitions {
                let action = try #require(step.action)
                #expect(await office.state == step.before.state)
                try await office.send(action)
                #expect(await office.state == step.after.state)
            }

            let location = try #require(witness.invariantLocation(for: .oneSeat))
            let description = selection.testDescription
            #expect(description.contains("Expected at most 1 booking. Observed buyers [1, 2]."))
            #expect(description.contains(location.description))
            #expect(description.contains("booked [1] → [1, 2]") || description.contains("booked [2] → [1, 2]"))
        case .exhausted(let graph):
            let states = graph.transitions.keys.map(\.state)
            #expect(states.count == 5)
            #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 6)
            #expect(Set(states.flatMap(\.booked)) == [1, 2])
            #expect(states.allSatisfy { $0.booked.count + $0.pending.count <= 1 })

            var live = start
            try live.send(.begin(buyer: 1))
            let held = live.snapshot
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "Another buyer holds the reservation")) { try live.send(.begin(buyer: 2)) }
            #expect(live.snapshot == held)
            try live.send(.approve(buyer: 1))
            #expect(live.state.booked == [1])
        default:
            Issue.record("Expected an exhausted check or a safety counterexample")
        }
    }
}

private struct SeatPolicyEvidence: CustomTestStringConvertible {
    let report: CheckReport<TicketOffice.Machine>
    let reserveFirst: Bool

    private var expected: ValidationExpectation { reserveFirst ? .satisfied : .violated }
    private var observed: ValidationExpectation? { report.propertyResults[.oneSeat]?.observed }

    func matchesPolicy() -> Bool {
        observed == expected
            && report.coverage.stopReason == (reserveFirst ? .exhausted : .counterexample)
            && report.selectionSummary == (reserveFirst ? .metWithinScope : .failed)
    }

    var testDescription: String {
        let verdict = observed.map { String(describing: $0) } ?? "unavailable"
        var lines = [
            "reserveFirst=\(reserveFirst) · \(report.coverage.oneLineSummary)",
            "oneSeat expected \(expected) · observed \(verdict)"
        ]
        guard case .counterexample(let witness) = report.outcome,
              let initial = witness.transitions.initialSnapshot,
              let final = witness.transitions.last?.after else { return lines.joined(separator: "\n") }

        lines.append("Expected at most 1 booking. Observed buyers \(final.state.booked.sorted()).")
        if let source = witness.invariantLocation(for: .oneSeat) {
            lines.append("oneSeat · \(source.description)")
        }
        lines.append("Initial · pending \(initial.state.pending.sorted()), booked \(initial.state.booked.sorted())")
        for step in witness.transitions {
            let before = step.before.state
            let after = step.after.state
            var changes: [String] = []
            if before.pending != after.pending {
                changes.append("pending \(before.pending.sorted()) → \(after.pending.sorted())")
            }
            if before.booked != after.booked {
                changes.append("booked \(before.booked.sorted()) → \(after.booked.sorted())")
            }
            let action = step.action.map { String(describing: $0) } ?? "Action unavailable"
            let difference = changes.isEmpty ? "Public fields unchanged" : changes.joined(separator: ", ")
            lines.append("\(step.id) · \(action) · \(difference)")
        }
        return lines.joined(separator: "\n")
    }
}
