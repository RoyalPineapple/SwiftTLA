@_spi(Checking) @testable import SwiftTLA
import Testing

/// One arrival's answers, and the policy it runs under: the first three bits are the policy, the rest the answers.
private struct ArrivalCase {
    let usesView, stopOnViolation, stopOnReachability: Bool
    let frozen, permitted, holds, seen, moved, found, violated: Bool

    init(_ bits: Int) {
        func bit(_ index: Int) -> Bool { bits >> index & 1 == 1 }
        (usesView, stopOnViolation, stopOnReachability) = (bit(0), bit(1), bit(2))
        (frozen, permitted, holds, seen, moved, found, violated) = (bit(3), bit(4), bit(5), bit(6), bit(7), bit(8), bit(9))
    }

    var configuration: ArrivalReview.Interleaving.Configuration {
        .init(usesView: usesView, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability)
    }
}

/// The questions `CheckerRun` asks for one successor and what it decides, written from its `inspect` with the
/// same `AdmissionPolicy` rules, and independent of `ArrivalReview`.
private func validator(_ a: ArrivalCase) -> [ArrivalReview.Interleaving.Output] {
    var asked: [ArrivalReview.Interleaving.Output] = []
    func claims(excluded: Bool, redirected: Bool) -> AdmissionPolicy.Finding {
        asked += [.reachability, .invariants]
        if AdmissionPolicy.temporalProbeRequired(excluded: excluded, collision: redirected) { asked.append(.temporal) }
        return AdmissionPolicy.decisiveFinding(failed: a.violated, reached: a.found, stopOnViolation: a.stopOnViolation,
                                               stopOnReachability: a.stopOnReachability)
    }
    if a.frozen { return [.skip] }
    var excludedAtBoundary = false
    switch AdmissionPolicy.successorBeforeIdentity(permitted: a.permitted, view: a.usesView) {
    case .actionBoundary: excludedAtBoundary = true
    case .stateConstraint:
        asked.append(.checkConstraint)
        excludedAtBoundary = !a.holds
    case .lookup: break
    }
    if excludedAtBoundary {
        switch claims(excluded: true, redirected: false) {
        case .violation: return asked + [.violation]
        case .reachability: return asked + [.goal]
        case .keepGoing: return asked + [.skip]
        }
    }
    asked.append(.lookUpIdentity)
    let redirected = a.seen && a.moved
    switch AdmissionPolicy.successorAfterIdentity(view: a.usesView, known: a.seen, collision: redirected) {
    case .retain: return asked + [.retain(state: 1)]
    case .probeAndRetain: return asked + [.probeTemporal, .retain(state: 1)]
    case .inspect: break
    }
    var admitted = true
    if !a.usesView {
        asked.append(.checkConstraint)
        admitted = a.holds
    }
    switch claims(excluded: !admitted, redirected: redirected) {
    case .violation: return asked + [.violation]
    case .reachability: return asked + [.goal]
    case .keepGoing: return asked + [!admitted ? .skip : (a.seen ? .retain(state: 1) : .admit)]
    }
}

struct ArrivalReviewTests {
    @Test("Every arrival under every policy asks the validator's questions in its order and reaches its decision")
    func decisionsMatchTheValidator() throws {
        for bits in 0..<1024 {
            let arrival = ArrivalCase(bits)
            var review = try ArrivalReview.Interleaving.makeMachine(configuration: arrival.configuration)
            var outputs = try review.send(.arrive(frozen: arrival.frozen, permitted: arrival.permitted))
            var asked: [ArrivalReview.Interleaving.Output] = []
            while let output = outputs.first {
                #expect(outputs.count == 1, "bits \(bits): \(outputs)")
                asked.append(output)
                switch output {
                case .checkConstraint: outputs = try review.send(.constraint(holds: arrival.holds))
                case .lookUpIdentity: outputs = try review.send(.identity(state: arrival.seen ? 1 : 0, moved: arrival.moved))
                case .probeTemporal, .temporal: outputs = try review.send(.probed(violation: false))
                case .reachability: outputs = try review.send(.observedGoal(found: arrival.found))
                case .invariants: outputs = try review.send(.safety(violation: arrival.violated))
                case .skip, .retain, .admit, .violation, .goal: outputs = []
                }
            }
            #expect(asked == validator(arrival), "bits \(bits)")
            #expect(try review._liveState.phase == .idle, "bits \(bits)")
        }
    }

    @Test("Each policy's review is exhaustively checked and keeps its invariants")
    func everyPolicyChecks() throws {
        typealias Check = ArrivalReview.Interleaving
        var counts: [Int] = []
        for policy in 0..<8 {
            let report = try Check.makeMachine(configuration: ArrivalCase(policy).configuration).checkReport(
                properties: Set(Check.Property.allCases), checkDeadlock: false, maximumStates: 10_000)
            guard case .exhausted(let reached) = report.outcome else {
                Issue.record("policy \(policy): \(report)")
                return
            }
            counts.append(reached.stateCount)
        }
        print("arrival review states per policy: \(counts)")
    }

    @Test("An arrival rejected before identity cannot carry the prior state's number")
    func clearIdentity() throws {
        var review = try ArrivalReview.Interleaving.makeMachine(configuration: .init(
            usesView: false, stopOnViolation: false, stopOnReachability: false))
        for state in [1, 3] {
            _ = try review.send(.arrive(frozen: false, permitted: true))
            let retained = try review.send(.identity(state: state, moved: false))
            try #require(retained == [.retain(state: state)])
            let seen = try review._liveState
            try #require(seen.seenState == state && seen.known)
            let skipped = try review.send(.arrive(frozen: true, permitted: true))
            try #require(skipped == [.skip])
            let reset = try review._liveState
            #expect(reset.seenState == 0 && !reset.known)
        }
    }
}
