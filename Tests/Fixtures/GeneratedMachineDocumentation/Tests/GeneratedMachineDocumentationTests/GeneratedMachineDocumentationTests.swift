import Foundation
import SwiftTLACompiler
import Testing
@testable import GeneratedMachineDocumentation
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting

struct GeneratedMachineDocumentationTests {

    @Test("an independent write beside an algorithm can compile and render its frame")
    func independentWriteBesideAlgorithm() throws {
        let rendered = try CompiledModel(source: #"""
            @TLAModel
            struct IndependentWrite {
                private(set) var value = 0
                @Action mutating func copy() { value = 3 }
                @Process private static func control() async throws { try await resetThenCopy() }
                @Step private mutating func resetThenCopy() { value = 4 }
            }
            """#, declarationNamed: "IndependentWrite").render()
        let copy = try #require(rendered.actions.first { $0.sourceName == "copy" })
        let clause = try #require(rendered.tlaBundle.tla.split(separator: "\n").first {
            $0.hasPrefix("\(copy.renderedName) == ")
        })
        #expect(clause.contains("UNCHANGED pc"))
    }
    @Test("authored field copies read preceding writes and export the same ordered assignments")
    func copiesUseTheWorkingState() throws {
        var machine = try OrderedFieldCopyModel.Machine.makeMachine()
        try machine.step(.copy)
        let after = machine.state
        #expect(after == .init(x: 4, y: 2, z: 2))
        try machine.step(.copyThenReset)
        #expect(machine.state == .init(x: 0, y: 7, z: 2))
        try machine.step(.resetThenCopy)
        #expect(machine.state == .init(x: 0, y: 0, z: 2))
        try machine.step(.accumulate)
        #expect(machine.state == .init(x: 3, y: 3, z: 2))
        // The same model with explicit assignments: its export is the expected text.
        let reference = try CompiledModel(source: #"""
            @TLAModel
            struct OrderedFieldCopyModel {
                private(set) var x = 2
                private(set) var y = 3
                private(set) var z = 4
                @Action mutating func copy() { y = x; x = z; z = y }
                @Action mutating func copyThenReset() { x = 7; y = x; x = 0 }
                @Action mutating func resetThenCopy() { x = 7; x = 0; y = x }
                @Action mutating func accumulate() { y = y + 3; x = x + y }
                @Action mutating func overflow() { x = 9_223_372_036_854_775_807; x = x + y }
            }
            """#, declarationNamed: "OrderedFieldCopyModel").render().tlaBundle
        let emitted = try compiledModel("OrderedFieldCopyModel", in: "OrderedFieldCopyModel.swift").render().tlaBundle
        #expect(emitted.tla == reference.tla)
        #expect(emitted.cfg == reference.cfg)
    }

    @Test("integer += runs the same update that explicit assignment exports")
    func integerAdditionAssignment() throws {
        var machine = try SequentialCounter.Machine.makeMachine()
        try machine.step(.advance)
        #expect(machine.state.value == 1)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.step(.advance) }

        let expected = try CompiledModel(source: #"""
            @TLAModel
            struct SequentialCounter {
                private(set) var value = 0
                @TLAName("counter") @Process private static func count() async throws { try await advance() }
                @Step private mutating func advance() throws { try #when(value < 5); value = value + 1 }
            }
            """#, declarationNamed: "SequentialCounter").render().tlaBundle
        let actual = try compiledModel("SequentialCounter", in: "../../Sources/GeneratedMachineDocumentation/SequentialCounter.swift").render().tlaBundle
        #expect(actual.tla == expected.tla)
        #expect(actual.cfg == expected.cfg)
    }

    @Test("integer += reads preceding writes")
    func additionAssignmentEvaluatesTheWholeRightOperand() throws {
        var successful = try AdditionAssignmentModel.Machine.makeMachine(.init(value: 0))
        try successful.step(.advance)
        #expect(successful.state.value == Int.max)
    }

    @Test("the documented generated export exposes its module and configuration")
    func generatedExportMatchesGuide() throws {
        let bundle = try compiledModel("BoundedCounter", in: "../../Sources/GeneratedMachineDocumentation/BoundedCounter.swift").render().tlaBundle
        #expect(bundle.root.name == "BoundedCounter")
        #expect(bundle.tla.contains("---- MODULE BoundedCounter ----"))
        #expect(bundle.cfg.contains("SPECIFICATION Spec"))
    }

    @Test("the clock’s one claim, validTime, is exported as one predicate and one INVARIANT line")
    func clockExportsValidTime() throws {
        #expect(ClockModel.Machine.Property.allCases == [.validTime])
        #expect(ClockModel.Machine.formalPropertyNames == [.validTime: "validTime"])

        let clockSource = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/GeneratedMachineDocumentation/READMEClockModel.swift")
        let module = try CompiledModel(source: String(contentsOf: clockSource, encoding: .utf8), declarationNamed: "ClockModel")
            .render().tlaBundle.root
        let predicate = "validTime == (IF (IF (IF (hour >= 0) THEN (hour <= 23) ELSE FALSE) THEN (IF (minute >= 0) THEN (minute <= 59) ELSE FALSE) ELSE FALSE) THEN (IF (second >= 0) THEN (second <= 59) ELSE FALSE) ELSE FALSE)"
        #expect(module.tla.split(separator: "\n").filter { $0.hasPrefix("validTime ==") } == [Substring(predicate)])
        let cfg = try #require(module.cfg)
        #expect(cfg.split(separator: "\n").filter { $0.hasPrefix("INVARIANT ") } == [
            "INVARIANT TypeOK", "INVARIANT __SwiftTLAEvaluationOK", "INVARIANT validTime"
        ])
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
            .render()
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
        try machine.step(.tick)
        #expect(transitionBefore == initial)
        #expect(machine.state == .init(hour: time.3, minute: time.4, second: time.5))
        #expect(try machine.violatedInvariants(checking: [.validTime], atLevel: 1).isEmpty)
    }

    @Test("an inclusive hour range preserves the explicit bounds and their midnight failure")
    func hourRangePreservesBounds() throws {
        let expected = try CompiledModel(source: #"""
            @TLAModel
            struct HourRangeFixture {
                private(set) var hour: Int = -1
                @Process private static func clock() async throws { while true { try await tick() } }
                @Step private mutating func tick() { hour = hour + 1 }
                @TLAName("ValidHour") @Invariant var validHour: Bool { hour >= 0 && hour <= 23 }
            }
            """#, declarationNamed: "HourRangeFixture").render().tlaBundle
        let generated = try compiledModel("HourRangeFixture", in: "HourRangeFixture.swift").render().tlaBundle
        #expect(generated.tla == expected.tla)
        #expect(generated.cfg == expected.cfg)

        var clock = try HourRangeFixture.Machine.makeMachine()
        #expect(try clock.violatedInvariants(checking: [.ValidHour], atLevel: 1) == [.ValidHour])
        for hour in 0...23 {
            try clock.step(.tick)
            #expect(clock.state.hour == hour)
            #expect(try clock.violatedInvariants(checking: [.ValidHour], atLevel: 1).isEmpty)
        }
        let report = try clock.checkReport(properties: [.ValidHour], checkDeadlock: false, maximumStates: 2)
        #expect(report.description.contains(".tick → hour: 24"))
        #expect(report.searchIdentity == .fullSnapshot)
        #expect(report.context.startingSelection == .currentSnapshot)
        #expect(report.startingSnapshots == [clock.snapshot])
        #expect(report.propertyResults[.ValidHour]?.observed == .violated)
        #expect(report.selectionSummary == .failed)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected one tick from 23 to violate ValidHour")
            return
        }
        #expect(witness.violations == [.invariant(.ValidHour)])
        #expect(witness.trace.map(\.action) == [nil, .tick])
        #expect(try clock.replay(witness).state.hour == 24)

        let location = try #require(witness.invariantLocation(for: .ValidHour))
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("HourRangeFixture.swift")
        #expect(URL(fileURLWithPath: location.file).standardizedFileURL == source.standardizedFileURL)
        let lines = try String(contentsOf: source, encoding: .utf8).components(separatedBy: "\n")
        let line = try #require(lines.firstIndex { $0.contains("@TLAName(\"ValidHour\") @Invariant") })
        #expect(location.line == line + 1)
        #expect(report.description.contains("Authored invariant (at build): \(location)"))

        let replay = try witness.replay(from: clock)
        #expect(replay.dispatch == .publicSend)
        #expect(clock.state.hour == 23)
        #expect(replay.machine.snapshot == witness.trace.last?.state)
        #expect(try replay.machine.violatedInvariants(checking: [.ValidHour], atLevel: 2) == [.ValidHour])
    }

    @Test("the README clock holds validTime from every start, and a ten-state limit decides nothing")
    func clockReport() async throws {
        let report = try await #check(ClockModel.self)
        #expect(report.outcome == .held)
        #expect(report.claims == ["validTime": .held])
        #expect(report.distinctStates == 86_400)

        var limited: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            limited = try await #check(ClockModel.self, maximumStates: 10)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("ClockModel") }
        }
        #expect(limited?.outcome == .stateLimitReached)
        #expect(limited?.claims["validTime"] == .undetermined)
        #expect(limited?.maximumStates == 10)
    }

    @Test("two tick sends cross midnight and advance one more second")
    func ticksAcrossMidnight() throws {
        var clock = try ClockModel.Machine.makeMachine(.init(hour: 23, minute: 59, second: 59))
        try clock.step(.tick)
        let midnightAfter = clock.state
        #expect(midnightAfter == .init(hour: 0, minute: 0, second: 0))
        let nextBefore = clock.state
        try clock.step(.tick)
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
            #expect(throws: error) { try machine.step(.pick) }
            #expect(machine.snapshot == before)
        }
    }

    @Test("bounded machine preserves state when a disabled action is rejected")
    func disabledActionRetainsSnapshot() throws {
        var machine = try BoundedCounter.Machine.makeMachine()
        let transitionBefore = machine.state
        try machine.step(.advance)
        let beforeFailure = machine.state

        #expect(transitionBefore.value == 0)
        let isEnabled = try machine.isEnabled(.advance)
        #expect(isEnabled == false)
        #expect(machine.state.value == 1)
        #expect(throws: GeneratedMachineError.self) {
            try machine.step(.advance)
        }
        #expect(machine.state == beforeFailure)
    }

    @Test("The same advance repeats independently and stops at its sequential control boundary")
    func independentAndSequentialAdvance() throws {
        var independent = try IndependentCounter.Machine.makeMachine()
        var sequential = try SequentialCounter.Machine.makeMachine()
        try independent.step(.advance)
        try sequential.step(.advance)
        #expect(independent.state.value == 1)
        #expect(sequential.state.value == 1)
        #expect(try independent.isEnabled(.advance))
        #expect(try !sequential.isEnabled(.advance))

        for expected in 2...5 {
            try independent.step(.advance)
            #expect(independent.state.value == expected)
        }
        let atGuard = independent.snapshot
        let atStop = sequential.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try independent.step(.advance) }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try sequential.step(.advance) }
        try sequential.step(.Terminating)
        #expect(independent.snapshot == atGuard)
        #expect(sequential.snapshot == atStop)
    }

    @Test("a standalone consumer checks its generated machine with #check")
    func checksGeneratedMachineWithoutTLC() async throws {
        let report = try await #check(BoundedCounter.self)
        #expect(report.gateNotice == nil)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
    }

    @Test("generated actor owns the generated machine")
    func generatedActorExposesDocumentedBehavior() async throws {
        let actor = try await IndependentCounter.Machine.Actor()
        try await actor.send(.advance)
        #expect(await actor.state.value == 1)

        // A process runs until it is quiet before the actor accepts any input.
        let process = try await BoundedCounter.Machine.Actor()
        #expect(await process.state.value == 1)
    }
}

private func compiledModel(_ name: String, in file: String) throws -> CompiledModel {
    let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(file)
    return try CompiledModel(contentsOf: source, declarationNamed: name)
}
