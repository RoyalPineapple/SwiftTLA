import SwiftTLA
import Testing
import UpstreamParity

struct SupersededAssignmentTests {
    private typealias Model = SupersededAssignmentModel

    @Test("A superseded RHS can fail after earlier writes and prevent the whole send")
    func supersededOverflowRollsBack() throws {
        let starts = try Model.Machine.initialMachines()
        #expect(starts.map(\.state.limit).sorted() == [Int.max - 1, Int.max])
        let success = try #require(starts.first { $0.state.limit == Int.max - 1 })
        let failure = try #require(starts.first { $0.state.limit == Int.max })
        #expect(success.state == Model.State(count: 0, note: 0, flagged: false, limit: Int.max - 1))
        #expect(failure.state == Model.State(count: 0, note: 0, flagged: false, limit: Int.max))

        let target = Model.State(count: 6, note: 7, flagged: true, limit: Int.max - 1)
        #expect(try success.successors(for: .advance).map(\.state) == [target])
        var committed = success
        try committed.send(.advance)
        #expect(committed.state == target)

        let reason = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
        #expect(throws: reason) { try failure.successors(for: .advance) }
        var attempted = failure
        #expect(throws: reason) { try attempted.send(.advance) }
        #expect(attempted.snapshot == failure.snapshot)

        let outcome = try MachineValidator.run(initialMachines: [failure], maximumStates: 2,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
        #expect(outcome.edges == 0)
        #expect(outcome.completion == .evaluationFailure(reason))
        let history = try #require(outcome.orderedActionFailureHistory)
        try #require(history.count == 1)
        let occurrence = history[0]
        #expect(occurrence.source == 0)
        let event = occurrence.failure
        #expect(event.action == 0)
        #expect(event.location == .arm(0))
        #expect(event.target == 0)
        #expect(event.reason == reason)
        #expect(event.before.map(\.target) == [0, 1, 2, 0])
        #expect(event.before.map(\.value) == [.int(3), .int(7), .bool(true), .int(4)])
        let bindings = event.before.map(\.binding)
        #expect(Set(bindings).count == 4)
        #expect(!bindings.contains(event.site))
    }

    @Test("Pinned TLC checks the actual action and its ordered overflow history", .enabled(if: pinnedTLCIsInstalled),
          arguments: [Int.max - 1, Int.max])
    func emittedSupersededAssignmentOutcome(limit: Int) throws {
        let rendered = try compiledFixture(Model.self, in: "SupersededAssignmentFixtures.swift").render()
        let bundle = rendered.tlaBundle
        try #require(bundle.usesConfiguredInt64)
        // The probe extends the unmodified export. It supplies the expected result without regenerating the action.
        try #require(bundle.imports.isEmpty)
        let action = try #require(rendered.actions.first { $0.sourceName == "advance" }).emittedBaseName
        let history = "__SwiftTLAActionFailureHistory0"
        // Fixed wire vectors are written independently of the compiler and decoder.
        let zero = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 0>>"#
        let one = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>"#
        let three = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 3>>"#
        let four = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 4>>"#
        let six = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 6>>"#
        let seven = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 7>>"#
        let maxMinusOne = #"<<"__SwiftTLA_UTF8_V1__INT64", 32767, 65535, 65535, 65534>>"#
        let max = #"<<"__SwiftTLA_UTF8_V1__INT64", 32767, 65535, 65535, 65535>>"#
        let overflows = limit == Int.max
        let startLimit = overflows ? max : maxMinusOne
        let expected = if overflows {
            """
            Outcome == /\\ count = \(zero) /\\ note = \(zero) /\\ flagged = FALSE /\\ limit = \(startLimit)
                       /\\ ~ENABLED \(action)
                       /\\ LET history == \(history)
                          IN IF Len(history) # 1 THEN FALSE ELSE
                             LET failure == history[1]
                                 before == failure.before
                             IN /\\ failure.action = 0 /\\ failure.branch = 0 /\\ failure.target = 0
                                /\\ failure.payload = <<"integerOverflow", "addition", <<\(max), \(one)>>>>
                                /\\ IF Len(before) # 4 THEN FALSE ELSE
                                       /\\ <<before[1].target, before[2].target, before[3].target, before[4].target>> = <<0, 1, 2, 0>>
                                       /\\ <<before[1].value, before[2].value, before[3].value, before[4].value>> = <<\(three), \(seven), TRUE, \(four)>>
            """
        } else {
            """
            Outcome == /\\ limit = \(startLimit) /\\ \(history) = <<>>
                       /\\ IF count = \(zero) THEN note = \(zero) /\\ flagged = FALSE /\\ ENABLED \(action)
                           ELSE count = \(six) /\\ note = \(seven) /\\ flagged = TRUE
            """
        }
        let probe = "SupersededAssignmentProbe"
        let source = """
            ---- MODULE \(probe) ----
            EXTENDS \(bundle.root.name), Sequences, TLC
            ProbeInit == Init /\\ limit = \(startLimit)
            ProbeNext == (count = \(zero)) /\\ \(action)
            \(expected)
            ExpectedStates == TLCGet("stats").distinct = \(overflows ? 1 : 2)
            ====
            """
        let cfg = """
            INIT ProbeInit
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT Outcome
            POSTCONDITION ExpectedStates
            """
        let id = overflows ? "superseded-overflow" : "superseded-success"
        let result = try pinnedTLCRun(modules: [(bundle.root.name, bundle.root.tla), (probe, source)],
            root: probe, cfg: cfg, id: id,
            dependencies: [.init(importingModule: probe, importedModule: bundle.root.name, structuralPath: [])])
        try #require(result.outcome == .completed, "\(result.output)")
        print("Semantic probe · \(id) · TLC=completed")
    }
}
