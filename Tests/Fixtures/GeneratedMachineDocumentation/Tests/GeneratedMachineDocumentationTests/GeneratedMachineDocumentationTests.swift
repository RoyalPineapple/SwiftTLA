import Foundation
import Testing
@testable import GeneratedMachineDocumentation
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting

struct GeneratedMachineDocumentationTests {

    @Test("authored field copies read preceding writes in the same action")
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
    }

    @Test("integer += updates once before the process ends")
    func integerAdditionAssignment() throws {
        var machine = try SequentialCounter.Machine.makeMachine()
        try machine.step(.advance)
        #expect(machine.state.value == 1)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "The process is not at this step")) { try machine.step(.advance) }
    }

    @Test("integer += reads preceding writes")
    func additionAssignmentEvaluatesTheWholeRightOperand() throws {
        var successful = try AdditionAssignmentModel.Machine.makeMachine(.init(value: 0))
        try successful.step(.advance)
        #expect(successful.state.value == Int.max)
    }

    @Test func clockPropertyIdentity() {
        #expect(ClockModel.Machine.Property.allCases == [.validTime])
        #expect(ClockModel.Machine.formalPropertyNames == [.validTime: "validTime"])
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
            let error: GeneratedMachineError = expected.isEmpty ? .noMatchingSuccessor(reason: "value == 0 does not hold") : .ambiguousAction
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
        let atStart = sequential.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "advance is a step inside the model, not an input")) { try sequential.send(.advance) }
        #expect(sequential.snapshot == atStart)
        try independent.send(.advance)
        try sequential.step(.advance)
        #expect(independent.state.value == 1)
        #expect(sequential.state.value == 1)
        #expect(try independent.isEnabled(.advance))
        #expect(try !sequential.isEnabled(.advance))

        for expected in 2...5 {
            try independent.send(.advance)
            #expect(independent.state.value == expected)
        }
        let atGuard = independent.snapshot
        let atStop = sequential.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "value < 5 does not hold")) { try independent.step(.advance) }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "The process is not at this step")) { try sequential.step(.advance) }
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
