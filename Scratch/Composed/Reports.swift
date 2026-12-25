import Foundation
@testable import SwiftTLA
import SwiftTLATesting

/// REPORTS=1: today's `#check` report text beside the composed Checker's, for each model, with `#check`'s own
/// arguments (every claim, stopping checked when the model has a process, no view).
struct ReportTally {
    var same = 0
    /// Differences only where the composed Checker keeps searching past today's first finding: it decides claims
    /// today leaves undetermined, and counts the states it went on to reach.
    var decidesMore: [String] = []
    var differ: [String] = []
    var unavailable: [String] = []

    mutating func compare<Machine: StateMachine>(_ name: String, _ machines: [Machine], checking: Set<Machine.Property>,
                                                 budget: Int) {
        let model = String(describing: Machine.self)
        // Its claim traps when evaluated, which `#check` reports from its child process; this comparison runs in one.
        if String(reflecting: Machine.self).contains("UnselectedPredicate") { return unavailable.append("\(name): its claim traps") }
        // The claims as `claims:` names them, when the scenario checks fewer than all.
        let selection = checking == Set(Machine.Property.allCases) ? [] : checking.map { property in
            Machine.claimSwiftNames[property] ?? Machine.propertyDisplayNames[property] ?? String(describing: property)
        }.sorted()
        let today: SwiftTLATesting.CheckReport
        do {
            today = try checkReport(named: model, claims: selection, failing: [], fairness: nil, maximumStates: budget) { machines }
        } catch {
            return unavailable.append("\(name): today's check: \(error)")
        }
        let composed: SwiftTLATesting.CheckReport
        do {
            composed = try composedCheckReport(named: model, claims: selection, failing: [], fairness: nil,
                                               maximumStates: budget) { machines }
        } catch {
            return unavailable.append("\(name): composed: \(error)")
        }
        if today.description == composed.description { return same += 1 }
        let left = today.description.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let right = composed.description.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let pairs = (0..<max(left.count, right.count)).map { index in
            (index < left.count ? left[index] : "", index < right.count ? right[index] : "")
        }.filter { $0.0 != $0.1 }
        let counts = ["Distinct states:", "Transitions:", "Depth:"]
        let more = left.count == right.count && pairs.allSatisfy { today, composed in
            if counts.contains(where: { today.trimmingCharacters(in: .whitespaces).hasPrefix($0) }) { return true }
            return Self.claimsDecideMore(today: today, composed: composed)
        }
        if more { decidesMore.append(name) } else { differ.append(name) }
        print("REPORT \(more ? "DECIDES MORE" : "DIFFERS") \(name)")
        for (today, composed) in pairs { print("  today:    \(today)\n  composed: \(composed)") }
    }

    /// Whether two `Claims:` lines agree wherever today's decides.
    static func claimsDecideMore(today: String, composed: String) -> Bool {
        func results(_ line: String) -> [String: String]? {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("Claims: ") else { return nil }
            var results: [String: String] = [:]
            for claim in text.dropFirst("Claims: ".count).components(separatedBy: ", ") {
                let result = ["not reached", "undetermined", "violated", "reached", "held"].first { claim.hasSuffix(" " + $0) }
                guard let result else { return nil }
                results[String(claim.dropLast(result.count + 1))] = result
            }
            return results
        }
        guard let left = results(today), let right = results(composed), left.keys == right.keys else { return false }
        return left.allSatisfy { $0.value == "undetermined" || $0.value == right[$0.key] }
    }

    func summary() -> String {
        for line in unavailable { print("UNAVAILABLE \(line)") }
        return "reports: \(same) the same, \(decidesMore.count) where the composed Checker decides more, "
            + "\(differ.count) differ, \(unavailable.count) unavailable"
    }
}

enum Reports {
    static let on = ProcessInfo.processInfo.environment["REPORTS"] != nil
    nonisolated(unsafe) static var tally = ReportTally()
}
