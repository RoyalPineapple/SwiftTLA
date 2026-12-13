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
        #expect(success.state == Model.State(count: 0, note: 0, limit: Int.max - 1))
        #expect(failure.state == Model.State(count: 0, note: 0, limit: Int.max))

        let target = Model.State(count: 6, note: 7, limit: Int.max - 1)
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
        #expect(event.before.map(\.target) == [0, 1, 0])
        #expect(event.before.map(\.value) == [.int(3), .int(7), .int(4)])
        let bindings = event.before.map(\.binding)
        #expect(Set(bindings).count == 3)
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
        let word = ConfiguredInt64.literal
        let overflows = limit == Int.max
        let expected = if overflows {
            """
            Outcome == /\\ count = \(word(0)) /\\ note = \(word(0)) /\\ limit = \(word(limit))
                       /\\ ~ENABLED \(action)
                       /\\ LET history == \(history)
                          IN IF Len(history) # 1 THEN FALSE ELSE
                             LET failure == history[1]
                                 before == failure.before
                             IN /\\ failure.action = 0 /\\ failure.branch = 0 /\\ failure.target = 0
                                /\\ failure.payload = <<"integerOverflow", "addition", <<\(word(Int.max)), \(word(1))>>>>
                                /\\ IF Len(before) # 3 THEN FALSE ELSE
                                       /\\ <<before[1].target, before[2].target, before[3].target>> = <<0, 1, 0>>
                                       /\\ <<before[1].value, before[2].value, before[3].value>> = <<\(word(3)), \(word(7)), \(word(4))>>
            """
        } else {
            """
            Outcome == /\\ limit = \(word(limit)) /\\ \(history) = <<>>
                       /\\ IF count = \(word(0)) THEN note = \(word(0)) /\\ ENABLED \(action)
                           ELSE count = \(word(6)) /\\ note = \(word(7))
            """
        }
        let probe = "SupersededAssignmentProbe"
        let source = """
            ---- MODULE \(probe) ----
            EXTENDS \(bundle.root.name), Sequences, TLC
            ProbeInit == Init /\\ limit = \(word(limit))
            ProbeNext == (count = \(word(0))) /\\ \(action)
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
        let result = try pinnedTLCRun(modules: [(bundle.root.name, bundle.root.tla), (probe, source)],
            root: probe, cfg: cfg, id: overflows ? "superseded-overflow" : "superseded-success",
            dependencies: [.init(importingModule: probe, importedModule: bundle.root.name, structuralPath: [])])
        #expect(result.outcome == .completed, "\(result.output)")
    }
}
