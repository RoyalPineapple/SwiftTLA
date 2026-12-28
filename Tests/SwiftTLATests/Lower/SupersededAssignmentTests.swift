import SwiftTLA
import ModelRunSupport
import Testing
import UpstreamParity

struct SupersededAssignmentTests {
    private typealias Model = SupersededAssignmentModel

    // A start at `Int.max` overflows in the superseded write; the authored method traps there, so only the
    // export (below) checks that outcome.
    @Test("A superseded assignment keeps only its last write, and earlier writes to other fields stand")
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
    }

    #if os(macOS) || os(Linux)
    @Test("From a limit of Int.max the superseded write overflows and stops the process")
    func supersededOverflowStopsTheProcess() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            guard var failure = try SupersededAssignmentModel.Machine.initialMachines()
                .first(where: { $0.state.limit == Int.max }) else { return }
            guard failure.state.count == 0 else { return }
            try atTrap { try failure.step(.advance) }
        })
    }
    #endif

    @Test("Pinned TLC checks the actual action and its ordered overflow history", .enabled(if: pinnedTLCIsInstalled),
          arguments: [Int.max - 1, Int.max])
    func emittedSupersededAssignmentOutcome(limit: Int) throws {
        let turn = try CheckedTurn(machine: Model.Machine.self, in: "SupersededAssignmentFixtures.swift")
        let bundle = turn.bundle
        try #require(bundle.usesConfiguredInt64)
        // The probe extends the unmodified export. It supplies the expected result without regenerating the action.
        try #require(bundle.imports.isEmpty)
        let action = try turn.action("advance")
        let safety = try turn.safety("advance")
        let sites = try turn.sites("advance")
        let payload = try turn.failure("advance")
        let values = try turn.before("advance")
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
                       /\\ ~\(safety)
                       /\\ LET failure == \(sites)
                              before == failure.before
                          IN /\\ failure.action = 0 /\\ failure.branch = <<0>> /\\ failure.target = 0 /\\ failure.site = 4
                             /\\ \(payload) = <<"integerOverflow.addition", <<\(max), \(one)>>>>
                             /\\ IF Len(before) # 4 THEN FALSE ELSE
                                    /\\ <<before[1].target, before[2].target, before[3].target, before[4].target>> = <<0, 1, 2, 0>>
                                    /\\ \(values) = <<\(three), \(seven), TRUE, \(four)>>
            """
        } else {
            """
            Outcome == /\\ limit = \(startLimit) /\\ \(safety)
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
