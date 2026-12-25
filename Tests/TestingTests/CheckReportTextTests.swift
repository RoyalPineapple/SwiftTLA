@testable import CheckFixtures
@testable import SwiftTLATesting
import Testing

/// The report's text is what a reader sees first and what the issue at a `#check` says: the outcome, then what was
/// checked under which limits, what the search reached, a crash, and the trace with only the changed fields.
@Suite("A check report reads as a laid-out text with the trace's changes")
struct CheckReportTextTests {
    private static func step(_ action: String?, _ state: [String: String]) -> CheckReport.Step {
        CheckReport.Step(action: action, arguments: [:], state: state)
    }

    @Test("a violated claim leads with the claim, then the scope, the counts and each step's change")
    func violation() {
        let report = CheckReport(model: "OvershootingCounter", outcome: .violated("belowThree"),
            claims: ["belowThree": .violated], claimsLeftOut: [], constraintsApplied: [], fairnessAssumed: [],
            maximumStates: 1_000_000, distinctStates: 4, transitions: 4, depth: 4,
            trace: CheckReport.Trace(steps: [
                Self.step(nil, ["value": "0"]), Self.step("advance", ["value": "1"]),
                Self.step("advance", ["value": "2"]), Self.step("advance", ["value": "3"])
            ]), witnesses: [:])
        #expect(report.description == """
            OvershootingCounter violated belowThree.

            Checked
              Claims: belowThree violated
              Left out: none
              Constraints: none
              Fairness: none
              State limit: 1000000

            Reached
              Distinct states: 4
              Transitions: 4
              Depth: 4

            Trace
              0. start: value: 0
              1. advance: value: 0 → 1
              2. advance: value: 1 → 2
              3. advance: value: 2 → 3
            """)
    }

    @Test("a check that fingerprinted its VIEW states gives the chance that two fingerprints are equal")
    func viewFingerprintOdds() {
        var report = CheckReport(model: "Counter", outcome: .held, claims: ["belowThree": .held], claimsLeftOut: [],
            constraintsApplied: [], fairnessAssumed: [], maximumStates: 1_000_000, distinctStates: 529_243,
            transitions: 1_117_390, depth: 9, trace: nil, witnesses: [:])
        #expect(!report.description.contains("VIEW fingerprints"))
        report.viewFingerprintCollisionOdds = 7.6e-9
        #expect(report.description.contains("""
              Distinct states: 529243
              Transitions: 1117390
              Depth: 9
              VIEW fingerprints: about 7.6e-09 chance that two of the 529243 states' 64-bit fingerprints are equal, \
            which would merge two different VIEW values
            """))
    }

    @Test("a crash names what was running, what Swift said and where, and has no counts")
    func crash() {
        let crash = CheckReport.Crash(during: "action sell(seat: 3)",
            message: "Unexpectedly found nil while unwrapping an Optional value", file: "Checks/TicketOffice.swift",
            line: 12, signal: "SIGILL")
        let report = CheckReport(model: "TicketOffice", outcome: .crashed(crash), claims: ["noDoubleSale": .undetermined],
            claimsLeftOut: ["everySeatSells"], constraintsApplied: [], fairnessAssumed: nil,
            maximumStates: 64, distinctStates: nil, transitions: nil, depth: nil,
            trace: CheckReport.Trace(steps: [
                Self.step(nil, ["open": "true", "sold": "0"]),
                CheckReport.Step(action: "sell(seat: 1)", arguments: ["seat": "1"], state: ["open": "true", "sold": "1"])
            ]), witnesses: [:])
        #expect(report.description == """
            TicketOffice crashed in action sell(seat: 3): Unexpectedly found nil while unwrapping an Optional value.

            Checked
              Claims: noDoubleSale undetermined
              Left out: everySeatSells
              Constraints: none
              Fairness: not known: the check crashed before the search began
              State limit: 64

            Reached
              Not counted: the check crashed before the search finished

            Crash
              While running: action sell(seat: 3)
              Swift said: Unexpectedly found nil while unwrapping an Optional value
              At: Checks/TicketOffice.swift:12
              Signal: SIGILL

            Trace
              0. start: open: true, sold: 0
              1. sell(seat: 1): sold: 0 → 1
            """)
    }

    @Test("a cycle is marked where it starts and said to repeat, and verbose text shows every field")
    func cycle() {
        let trace = CheckReport.Trace(steps: [
            Self.step(nil, ["count": "0", "limit": "2"]), Self.step("advance", ["count": "1", "limit": "2"]),
            Self.step("advance", ["count": "0", "limit": "2"])
        ], cycleStart: 0)
        #expect(CheckReportText.steps(trace, verbose: false) == [
            "0. start: count: 0, limit: 2  ← the cycle starts here",
            "1. advance: count: 0 → 1",
            "2. advance: count: 1 → 0",
            "The last step returns to state 0; steps 1 to 2 repeat forever."
        ])
        #expect(CheckReportText.steps(trace, verbose: true)[1] == "1. advance: count: 1, limit: 2")
    }

    @Test("an action's arguments are read from the text Swift prints for it")
    func arguments() {
        #expect(ActionText.arguments("advance") == [:])
        #expect(ActionText.arguments("sell(seat: 3)") == ["seat": "3"])
        #expect(ActionText.arguments("move(to: [1, 2], 4)") == ["to": "[1, 2]", "1": "4"])
        #expect(ActionText.arguments(#"say(text: "a, b")"#) == ["text": #""a, b""#])
    }

    @Test("Swift's message and the line it names are read from what the runtime wrote")
    func runtimeFailure() {
        let fatal = RuntimeFailure("noise\nTests/Fixtures.swift:58: Fatal error: Unexpectedly found nil while "
            + "unwrapping an Optional value\n")
        #expect(fatal == RuntimeFailure(message: "Unexpectedly found nil while unwrapping an Optional value",
                                        file: "Tests/Fixtures.swift", line: 58))
        let overflow = RuntimeFailure("Thread 0 crashed:\n0 0x01 Swift runtime failure: arithmetic overflow at "
            + "/src/Fixtures.swift:44:15\n")
        #expect(overflow == RuntimeFailure(message: "arithmetic overflow", file: "/src/Fixtures.swift", line: 44))
        #expect(RuntimeFailure("Program crashed: Illegal instruction\n") == RuntimeFailure())
    }

    @Test("a recovered check keeps its limit and says why it searched concrete states")
    func recovered() {
        let concrete = CheckReport(model: "Store", outcome: .held, claims: [:], claimsLeftOut: [], constraintsApplied: [],
            fairnessAssumed: [], maximumStates: 1000, distinctStates: 12, transitions: 14, depth: 5, trace: nil, witnesses: [:])
        let report = concrete.recovered(because: .discoveryStopped)
        #expect(report.maximumStates == 1000)
        #expect(report.recovery == CheckReport.Recovery(reason: .discoveryStopped))
        #expect(report.reductionUnavailable == "concrete recovery: the model stopped while its linked members were explored")
        #expect(report.checkerDefect == nil)
        #expect(report.description.contains("""
              State limit: 1000
              Searched concrete states: the model stopped while its linked members were explored
            """))
    }

    @Test("a witness that did not replay is a defect the check reports, and an ordinary recovery is not")
    func checkerDefect() {
        let concrete = CheckReport(model: "Store", outcome: .held, claims: [:], claimsLeftOut: [], constraintsApplied: [],
            fairnessAssumed: [], maximumStates: 1000, distinctStates: 12, transitions: 14, depth: 5, trace: nil, witnesses: [:])
        #expect(concrete.recovered(because: .replayFailed).checkerDefect == "SwiftTLA's linked classes disagreed with the "
            + "concrete model. The result below comes from the concrete search. Please report this.")
        #expect(concrete.recovered(because: .projectionFailed).checkerDefect == nil)
        #expect(concrete.checkerDefect == nil)
    }

    @Test("a reduced check's count is labelled as explored keys, not reached states")
    func exploredKeys() {
        var report = CheckReport(model: "Store", outcome: .held, claims: [:], claimsLeftOut: [], constraintsApplied: [],
            fairnessAssumed: [], maximumStates: 1_000_000, distinctStates: nil, transitions: 9, depth: 4, trace: nil,
            witnesses: [:])
        report.exploredKeys = 8
        #expect(report.description.contains("""
            Reached
              Explored keys: 8, each a class of equivalent linked states, not a count of reached states
              Transitions: 9
            """))
    }
}
