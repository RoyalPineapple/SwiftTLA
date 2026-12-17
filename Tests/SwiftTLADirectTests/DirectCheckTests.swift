import SwiftTLADirect
import Testing

@Suite("A check runs the model's own compiled actions")
struct DirectCheckTests {
    typealias Step = DirectCheckReport<TicketOfficeDirectModel>.Step

    @Test("The Ticket Office that reserves first has five states and six transitions")
    func reservingTicketOfficeHolds() {
        // By hand: nothing pending; buyer 1 pending; buyer 2 pending; buyer 1 booked; buyer 2 booked.
        // Two begins from the first state, then an approve and a decline from each pending state.
        let report = check(TicketOfficeDirectModel(reserveFirst: true))
        #expect(report.outcome == .holds)
        #expect(report.states == 5)
        #expect(report.transitions == 6)
        #expect(report.distinctEdges == 6)
        #expect(report.depth == 2)
    }

    @Test("The Ticket Office that does not reserve books two seats in four steps")
    func unreservedTicketOfficeBreaksOneSeat() {
        let report = check(TicketOfficeDirectModel(reserveFirst: false))
        let office = { (pending: Set<Int>, booked: Set<Int>) in
            TicketOfficeDirectModel(reserveFirst: false, pending: pending, booked: booked)
        }
        #expect(report.outcome == .invariantViolated(name: "oneSeat", trace: [
            Step(action: "start", state: office([], [])),
            Step(action: ".begin(buyer: 1)", state: office([1], [])),
            Step(action: ".begin(buyer: 2)", state: office([1, 2], [])),
            Step(action: ".approve(buyer: 1)", state: office([2], [1])),
            Step(action: ".approve(buyer: 2)", state: office([], [1, 2]))
        ]))
    }

    @Test("A finding without a recorded trace carries its last step")
    func findingWithoutTraceKeepsLastStep() {
        let report = check(TicketOfficeDirectModel(reserveFirst: false), recordsTrace: false)
        let last = TicketOfficeDirectModel(reserveFirst: false, pending: [], booked: [1, 2])
        #expect(report.outcome == .invariantViolated(name: "oneSeat", trace: [Step(action: ".approve(buyer: 2)", state: last)]))
    }

    @Test("Fingerprints reach the same Ticket Office counts as whole states", arguments: [true, false])
    func fingerprintCountsMatchExactCounts(reserveFirst: Bool) {
        let exact = check(TicketOfficeDirectModel(reserveFirst: reserveFirst), comparison: .exact)
        let fingerprint = check(TicketOfficeDirectModel(reserveFirst: reserveFirst), comparison: .fingerprint64)
        #expect(fingerprint.comparison == .fingerprint64)
        #expect(fingerprint.states == exact.states)
        #expect(fingerprint.transitions == exact.transitions)
        #expect(fingerprint.outcome == exact.outcome)
    }

    @Test("Every combination of an action's choices runs once")
    func everyChoiceCombinationRuns() {
        // Two choices of two values: four runs. The maximum is 0 once and 1 three times: two edges, three states.
        let report = check(TwoCoinDirectModel())
        #expect(report.outcome == .holds)
        #expect(report.transitions == 4)
        #expect(report.distinctEdges == 2)
        #expect(report.states == 3)
        #expect(report.depth == 1)
    }

    @Test("An action that fails ends the check at the state it ran from")
    func failingActionIsReported() {
        let report = check(LimitedCounterDirectModel())
        typealias CounterStep = DirectCheckReport<LimitedCounterDirectModel>.Step
        #expect(report.outcome == .actionFailed(action: "advance", error: "LimitReached()", trace: [
            CounterStep(action: "start", state: LimitedCounterDirectModel(count: 0, log: [])),
            CounterStep(action: ".advance", state: LimitedCounterDirectModel(count: 1, log: [0])),
            CounterStep(action: ".advance", state: LimitedCounterDirectModel(count: 2, log: [0, 1]))
        ]))
        #expect(report.states == 3)
    }

    @Test("An action runs once for each value of its parameters, read from the state it starts in")
    func actionParametersRangeOverTheState() {
        // By hand: the delivered list is any ordered pick of the three messages. One empty, three of one, six of
        // two, six of three: 16 states and 15 deliveries. Each of the six full lists is then marked as urgent or
        // not: 12 more states and 12 more steps. `mark` is refused everywhere else.
        let report = check(MailboxDirectModel())
        #expect(report.outcome == .holds)
        #expect(report.states == 28)
        #expect(report.transitions == 27)
        #expect(report.distinctEdges == 27)
        #expect(report.depth == 4)
    }

    @Test("A step's label names the values the action took")
    func labelsNameParameterValues() throws {
        var model = MailboxDirectModel()
        model.pending = [2]
        var machine = DirectMachine(model)
        var label = ""
        try machine.send { label = try $0.step(0) }
        #expect(label == "deliver(2)")
        #expect(machine.state.delivered == [2])
    }
}
