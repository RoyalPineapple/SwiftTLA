@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

/// The same operands inside a checked offer fail before the author’s initializer runs.
@TLAModel
struct CheckedOfferBehindConstraint {
    private static let maximum = 9_223_372_036_854_775_807

    private(set) var pick: Int
    private(set) var total: Int

    init() {
        pick = #anyOf(0...1)
        total = #anyOf([pick + Self.maximum])
    }

    @Action mutating func reset() throws {
        try #when(pick == 1)
        pick = 0
    }

    @Constraint var leavesOutTheGoodStart: Bool { pick == 1 }
}

struct InitialFailureBehindConstraintTests {
    #if os(macOS) || os(Linux)
    @Test("The author's second initializer traps even when the constraint excludes the good start")
    func authoredOverflow() async throws {
        var captured: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            captured = try await #check(InitialFailureBehindConstraint.self, maximumStates: 4)
        } matching: { issue in
            issue.comments.contains {
                $0.rawValue.hasPrefix("InitialFailureBehindConstraint crashed in building the initial states [1/2]")
            }
        }
        let report = try #require(captured)
        guard case .crashed(let crash) = report.outcome else {
            Issue.record("Expected an arithmetic trap, got \(report.outcome)")
            return
        }
        #expect(crash.during == "building the initial states [1/2]")
        #expect(["SIGILL", "SIGTRAP"].contains(crash.signal))
        // An overflow can stop Swift without a backtrace. Check its cause whenever Swift reports it.
        if let message = crash.message { #expect(message.contains("arithmetic overflow")) }
        #expect(report.constraintsApplied == ["leavesOutTheGoodStart"])
        #expect(report.distinctStates == nil)
        #expect(report.transitions == nil)
        #expect(report.depth == nil)
        #expect(report.trace == nil)
    }
    #endif

    @Test("The checked offer reports the exact failed addition before either stop policy can admit a start",
          arguments: [false, true])
    func reportsTheInitialFailure(stopOnViolation: Bool) throws {
        let request = CheckRequest<CheckedOfferBehindConstraint.Machine>("initial", checking: [])
        do {
            _ = try request.runValidation(maximumStates: 4, checking: request.checking,
                stopOnViolation: stopOnViolation, stopOnReachability: false) { _ in
                Issue.record("An excluded start or failed offer reached the search")
            }
            Issue.record("The checker returned a verdict after a failed offer")
        } catch let event as InitialEvaluationFailure {
            #expect(event.site == .initializer(1))
            #expect(event.failure == .integerOverflow(.addition, operands: [1, Int.max]))
            let bindings = try event.formalBindingsBeforeFailure()
            let pick = try #require(TLAStateProjection.Token(validating: "pick"))
            #expect(bindings.value(for: pick) == .int(1))
            #expect(bindings.entries.count == 1)
        }
    }
}
