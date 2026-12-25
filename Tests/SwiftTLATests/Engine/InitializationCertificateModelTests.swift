import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// One entry of an initialization plan over variable numbers.
private typealias PlanEntry = (variable: Int, reads: [Int], complete: Bool, independent: Bool)

private enum Verdict: Equatable, CustomStringConvertible {
    case certified
    case completeState(entry: Int)
    case unavailable(entry: Int, missing: Set<Int>)
    case omitted
    case precedes(entry: Int, ready: Int)

    var description: String {
        switch self {
        case .certified: "certified"
        case .completeState(let entry): "complete state at \(entry)"
        case .unavailable(let entry, let missing): "unavailable \(missing.sorted()) at \(entry)"
        case .omitted: "omitted"
        case .precedes(let entry, let ready): "entry \(entry) precedes \(ready)"
        }
    }
}

private func generatedCertificate(count: Int, declared: Int, _ entries: [PlanEntry]) throws -> Verdict {
    var machine = try InitializationCertificate.Machine.makeMachine(
        configuration: .init(count: count, declared: declared, entries: entries))
    let bound = machine.configuration.stepBound
    #expect(try machine.runToCompletion(maximumSteps: bound) < bound)
    #expect(try machine.enabledActions() == [.Terminating])
    let certificate = machine.state
    switch certificate.reason {
    case 0: return .certified
    case 1: return .completeState(entry: certificate.offendingEntry)
    case 2:
        return .unavailable(entry: certificate.offendingEntry, missing: Set(entries[certificate.offendingEntry - 1].reads
            .filter { certificate.initializedBy[$0 - 1] == 0 && $0 <= declared }))
    case 3: return .omitted
    default: return .precedes(entry: certificate.offendingEntry, ready: certificate.offender)
    }
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(count: Int, declared: Int, _ entries: [PlanEntry]) throws -> String? {
    let report = try CheckRequest<InitializationCertificate.Machine>(
        "certificate", configuration: .init(count: count, declared: declared, entries: entries),
        checking: Set(InitializationCertificate.Machine.Property.allCases)).checkReport(maximumStates: 4_096)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

/// Every permutation of `1...count`.
private func permutations(_ count: Int) -> [[Int]] {
    guard count > 0 else { return [[]] }
    return permutations(count - 1).flatMap { shorter in
        (0...shorter.count).map { position in
            var longer = shorter
            longer.insert(count, at: position)
            return longer
        }
    }
}

/// Every plan that initializes each of `count` variables once, in every order, with every read set and
/// every choice of independent read sets.
private func completePlans(count: Int) -> [[PlanEntry]] {
    let numbers = (0..<count).map { $0 + 1 }
    return permutations(count).flatMap { order in
        (0..<(1 << (count * count))).flatMap { reads in
            (0..<(1 << count)).map { independent in
                order.enumerated().map { index, variable in
                    (variable, numbers.filter { reads & (1 << (index * count + $0 - 1)) != 0 }, false,
                     independent & (1 << index) != 0)
                }
            }
        }
    }
}

/// A plan of up to `count + 1` entries over `count` declared variables and one more, with repeated,
/// missing and undeclared variables, complete-state initializers and arbitrary reads.
private func randomPlan(count: Int, using generator: inout SeededGenerator) -> [PlanEntry] {
    (0..<Int.random(in: 0...(count + 1), using: &generator)).map { _ in
        (Int.random(in: 1...(count + 1), using: &generator),
         (0...count).map { $0 + 1 }.filter { _ in Int.random(in: 0..<3, using: &generator) == 0 },
         Int.random(in: 0..<8, using: &generator) == 0, Bool.random(using: &generator))
    }
}

struct InitializationCertificateModelTests {
    @Test("each failure names the first offender")
    func namesTheFirstOffender() throws {
        let cases: [([PlanEntry], Verdict)] = [
            ([(1, [], true, true)], .completeState(entry: 1)),
            ([(1, [], false, true), (2, [1, 3], false, true)], .unavailable(entry: 2, missing: [])),
            ([(2, [1], false, true), (1, [], false, true)], .unavailable(entry: 1, missing: [1])),
            ([(1, [], false, true), (1, [], false, true)], .unavailable(entry: 2, missing: [])),
            ([(1, [], false, true)], .omitted),
            ([(1, [], false, true), (2, [], false, true), (3, [], false, true)], .omitted),
            ([(2, [], false, true), (1, [], false, true)], .precedes(entry: 1, ready: 1)),
            ([(2, [], false, true), (1, [], false, false)], .certified)
        ]
        for (plan, verdict) in cases {
            #expect(try generatedCertificate(count: 3, declared: 2, plan) == verdict, "\(plan)")
        }
    }

    @Test("a check of every complete plan of up to two variables finds no violation and every run ends",
          arguments: 0...2)
    func checksEveryCompletePlan(count: Int) throws {
        for plan in completePlans(count: count) {
            let defect = try violation(count: count, declared: count, plan)
            #expect(defect == nil, "\(plan): \(defect ?? "")")
        }
    }

    @Test("a check of seeded random malformed plans finds no violation and every run ends")
    func checksRandomPlans() throws {
        var generator = SeededGenerator(state: 0x0C4E_C4ED)
        for _ in 0..<200 {
            let count = Int.random(in: 0...3, using: &generator)
            let plan = randomPlan(count: count, using: &generator)
            let defect = try violation(count: count + 1, declared: count, plan)
            #expect(defect == nil, "\(count) \(plan): \(defect ?? "")")
        }
    }

    @Test("a check rejects a read that names no variable")
    func rejectsMalformedPlans() throws {
        let scenario = CheckRequest<InitializationCertificate.Machine>(
            "malformed", configuration: .init(count: 1, declared: 1, entries: [(1, [2], false, true)]),
            checking: Set(InitializationCertificate.Machine.Property.allCases))
        #expect(throws: ExplorationError.assumptionViolated) { try scenario.checkReport(maximumStates: 64) }
    }
}
