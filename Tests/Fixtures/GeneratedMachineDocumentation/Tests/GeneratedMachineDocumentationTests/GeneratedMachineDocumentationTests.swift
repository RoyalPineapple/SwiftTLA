import Foundation
import SwiftTLANativeCompiler
import Testing
@testable import GeneratedMachineDocumentation
import SwiftTLA
import SwiftTLAMacros

struct GeneratedMachineDocumentationTests {

    @Test("authored field copies read preceding writes")
    func copiesUseTheWorkingState() throws {
        var machine = try OrderedFieldCopyModel.Machine.makeMachine()
        try machine.send(.copy)
        let after = machine.state
        #expect(after == .init(x: 4, y: 2, z: 2))
        try machine.send(.copyThenReset)
        #expect(machine.state == .init(x: 0, y: 7, z: 2))
        try machine.send(.resetThenCopy)
        #expect(machine.state == .init(x: 0, y: 0, z: 2))
        try machine.send(.accumulate)
        #expect(machine.state == .init(x: 3, y: 3, z: 2))
        let beforeOverflow = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 3])) {
            try machine.send(.overflow)
        }
        #expect(machine.snapshot == beforeOverflow)
    }

    @Test("integer += advances the counter once and then stops")
    func integerAdditionAssignment() throws {
        var machine = try SequentialCounter.Machine.makeMachine()
        try machine.send(.advance)
        #expect(machine.state.value == 1)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(.advance) }
    }

    @Test("integer += reads preceding writes and preserves the snapshot on overflow")
    func additionAssignmentEvaluatesTheWholeRightOperand() throws {
        var successful = try AdditionAssignmentModel.Machine.makeMachine(.init(value: 0))
        try successful.send(.advance)
        #expect(successful.state.value == Int.max)

        var failing = try AdditionAssignmentModel.Machine.makeMachine(.init(value: 1))
        let before = failing.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max - 3, 4])) {
            try failing.send(.advance)
        }
        #expect(failing.snapshot == before)
    }

    @Test("the documented generated export exposes its module and configuration")
    func generatedExportMatchesGuide() throws {
        let bundle = try compiledModel("BoundedCounter", in: "../../Sources/GeneratedMachineDocumentation/BoundedCounter.swift").render().tlaBundle
        #expect(bundle.root.name == "BoundedCounter")
        #expect(bundle.tla.contains("---- MODULE BoundedCounter ----"))
        #expect(bundle.cfg.contains("SPECIFICATION Spec"))
    }

    @Test("clockSafety selects the clock’s single validTime declaration")
    func clockSafetySelection() throws {
        let built = try ClockModel.spec.compile()
        #expect(built.description.invariants == ["validTime"])
        #expect(ClockModel.Machine.Property.allCases == [.validTime])
        #expect(ClockModel.Machine.formalPropertyNames == [.validTime: "validTime"])

        let selected = ClockChecks.clockSafety
        let clockSource = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/GeneratedMachineDocumentation/READMEClockModel.swift")
        let compiledClock = try CompiledModel(source: String(contentsOf: clockSource, encoding: .utf8), declarationNamed: "ClockModel")
        #expect(throws: CompilationDiagnostic.self) { try compiledClock.render(validation: "clockSafety") }
        let interaction = ClockChecks.clockCorrectness
        let results = try interaction.checkPublicActions()
        #expect(results.map(\.name) == ["midnightRollover"])
        #expect(results.map(\.verdict) == [.passed])
        #expect(try selected.checkPublicActions().isEmpty)
        let renderedInteraction = try compiledClock.render(validation: interaction)
        #expect(renderedInteraction.publicActionChecks.map(\.name) == ["midnightRollover"])
        #expect(try renderedInteraction.tlaBundle.root == compiledClock.render(validation: selected).tlaBundle.root)
        #expect(selected.checking.properties == [.validTime])
        let defaultModule = try compiledClock.render().tlaBundle.root
        let selectedModule = try compiledClock.render(validation: selected).tlaBundle.root
        let definitions = defaultModule.tla.split(separator: "\n").filter { $0.hasPrefix("validTime ==") }
        #expect(definitions.count == 1)
        for module in [defaultModule, selectedModule] {
            #expect(module.tla.split(separator: "\n").filter { $0.hasPrefix("validTime ==") } == definitions)
            let cfg = try #require(module.cfg)
            #expect(cfg.split(separator: "\n").filter { $0.hasPrefix("INVARIANT ") } == [
                "INVARIANT __SwiftTLAEvaluationOK", "INVARIANT validTime"
            ])
        }
    }

    @Test("the authored clock exposes a complete labeled tick from every initial time")
    func authoredClockGraph() throws {
        let initials = try ClockModel.Machine.initialMachines()
        let snapshots = Set(initials.map(\.snapshot))
        try #require(initials.count == 86_400 && snapshots.count == initials.count)
        var rows = ""
        for clock in initials {
            let successors = try clock.successors()
            guard successors.count == 1, let tick = successors.first, tick.action == .tick,
                  snapshots.contains(tick.machine.snapshot) else {
                Issue.record("Missing, additional, or non-closed tick at \(clock.state)")
                return
            }
            let source = try clock.formalProjection(of: clock.snapshot)
            let label = try clock.formalCall(for: tick.action)
            let destination = try tick.machine.formalProjection(of: tick.machine.snapshot)
            rows += "\(source)\t\(label)\t\(destination)\n"
        }
        Attachment.record(Array(rows.utf8), named: "Clock-ticks.tsv")
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/GeneratedMachineDocumentation/READMEClockModel.swift")
        let rendered = try CompiledModel(source: String(contentsOf: path, encoding: .utf8), declarationNamed: "ClockModel")
            .render(validation: ClockChecks.clockSafety)
        for file in rendered.tlaBundle.files {
            Attachment.record(Array(file.tla.utf8), named: file.name + ".tla")
        }
        Attachment.record(Array(try #require(rendered.tlaBundle.root.cfg).utf8), named: "Clock.cfg")
    }

    @Test("the clock tick selects the ordinary, minute, hour, and midnight updates",
          arguments: [(12, 59, 58, 12, 59, 59), (16, 19, 59, 16, 20, 0),
                      (12, 59, 59, 13, 0, 0)])
    func readmeClockRollovers(_ time: (Int, Int, Int, Int, Int, Int)) throws {
        let initial = ClockModel.State(hour: time.0, minute: time.1, second: time.2)
        var machine = try ClockModel.Machine.makeMachine(initial)
        let transitionBefore = machine.state
        try machine.send(.tick)
        #expect(transitionBefore == initial)
        #expect(machine.state == .init(hour: time.3, minute: time.4, second: time.5))
        #expect(try machine.violatedInvariants(checking: [.validTime], atLevel: 1).isEmpty)
    }

    @Test("an inclusive hour range preserves the explicit bounds and their midnight failure")
    func hourRangePreservesBounds() throws {
        var clock = try HourRangeFixture.Machine.makeMachine()
        #expect(try clock.violatedInvariants(checking: [.ValidHour], atLevel: 1) == [.ValidHour])
        for hour in 0...23 {
            try clock.send(.tick)
            #expect(clock.state.hour == hour)
            #expect(try clock.violatedInvariants(checking: [.ValidHour], atLevel: 1).isEmpty)
        }
        let report = try clock.checkReport(properties: [.ValidHour], checkDeadlock: false, maximumStates: 2)
        #expect(report.description.contains(".tick → hour: 24"))
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected one tick from 23 to violate ValidHour")
            return
        }
        #expect(witness.violations == [.invariant(.ValidHour)])
        #expect(witness.trace.map(\.action) == [nil, .tick])
        #expect(try clock.replay(witness).state.hour == 24)
    }

    @Test("the README clock report identifies the midnight start and the ten-state limit")
    func clockReport() throws {
        let clock = try ClockModel.Machine.makeMachine(.init(hour: 23, minute: 59, second: 59))
        let report = try clock.checkReport(properties: [.validTime], checkDeadlock: false, maximumStates: 10)
        #expect(report.description.contains("INCOMPLETE"))
        #expect(report.description.contains("validTime  UNDETERMINED"))
        #expect(report.description.contains("hour: 23, minute: 59, second: 59"))
        #expect(report.startingSnapshots == [clock.snapshot])
    }

    @Test("two tick sends cross midnight and advance one more second")
    func ticksAcrossMidnight() throws {
        var clock = try ClockModel.Machine.makeMachine(.init(hour: 23, minute: 59, second: 59))
        try clock.send(.tick)
        let midnightAfter = clock.state
        #expect(midnightAfter == .init(hour: 0, minute: 0, second: 0))
        let nextBefore = clock.state
        try clock.send(.tick)
        #expect(nextBefore == midnightAfter)
        #expect(clock.state == .init(hour: 0, minute: 0, second: 1))
    }

    @Test("guarded alternatives retain overlapping successors and skip later guards of a disabled alternative")
    func overlappingAlternatives() throws {
        for (input, expected) in [(0, [3, 4]), (1, [4, 5]), (2, [])] {
            var machine = try OverlappingGuards.Machine.makeMachine(.init(value: input))
            let before = machine.snapshot
            let successors = try machine.successors(for: .pick)
            #expect(successors.map(\.state.value).sorted() == expected)
            let error: GeneratedMachineError = expected.isEmpty ? .noMatchingSuccessor : .ambiguousAction
            #expect(throws: error) { try machine.send(.pick) }
            #expect(machine.snapshot == before)
        }
    }

    @Test("bounded machine preserves state when a disabled action is rejected")
    func disabledActionRetainsSnapshot() throws {
        var machine = try BoundedCounter.Machine.makeMachine()
        let transitionBefore = machine.state
        try machine.send(.advance)
        let beforeFailure = machine.state

        #expect(transitionBefore.value == 0)
        let isEnabled = try machine.isEnabled(.advance)
        #expect(isEnabled == false)
        #expect(machine.state.value == 1)
        #expect(throws: GeneratedMachineError.self) {
            try machine.send(.advance)
        }
        #expect(machine.state == beforeFailure)
    }

    @Test("checking a completed counter explores from its current snapshot")
    func checksFromCurrentSnapshot() throws {
        var counter = try SequentialCounter.Machine.makeMachine()
        try counter.send(.advance)
        let completed = counter.snapshot
        let result = try counter.check(properties: [], checkDeadlock: false, maximumStates: 1)
        guard case .exhausted(let graph) = result else {
            Issue.record("Expected a complete graph from the stopped counter")
            return
        }
        #expect(graph.initialStates == [completed])
        #expect(counter.snapshot == completed)
    }

    @Test("a standalone consumer checks its generated machine without parity infrastructure")
    func checksGeneratedMachineWithoutTLC() throws {
        var sawAdvance = false
        let result = try MachineValidator.run(
            initialMachines: [BoundedCounter.Machine.makeMachine()], maximumStates: 10,
            checking: ModelChecks(properties: [], checkDeadlock: false),
            stopOnViolation: false) { event in
                if case .edge(_, .advance, _) = event { sawAdvance = true }
            }
        guard case .exhausted = result.completion else {
            Issue.record("Expected exhaustive native checking")
            return
        }
        #expect(result.states == 2)
        #expect(sawAdvance)
    }

    @Test("generated actor owns the generated machine")
    func generatedActorExposesDocumentedBehavior() async throws {
        let actor = try BoundedCounter.Machine.Actor()

        try await actor.send(.advance)
        #expect(await actor.state.value == 1)
    }
}

private func compiledModel(_ name: String, in file: String) throws -> CompiledModel {
    let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(file)
    return try CompiledModel(contentsOf: source, declarationNamed: name)
}
