import Foundation
@testable import SwiftTLA
import SwiftTLATesting
import SwiftTLAMacros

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

/// STRUCTSIDE=1: the composed Checker over the author's struct (`CompositionSide`) beside the same Checker over the
/// generated machine (`MachineSide`), for every model whose struct the composer reads.
enum StructSide {
    static let on = ProcessInfo.processInfo.environment["STRUCTSIDE"] != nil
    nonisolated(unsafe) static var same = 0
    nonisolated(unsafe) static var differ: [String] = []
    nonisolated(unsafe) static var unread: [String] = []

    static func compare<Machine: StateMachine>(_ name: String, _ machines: [Machine], budget: Int) {
        do {
            let opened: CompositionSide?
            if let checked = Machine.self as? any _CompositionChecked.Type {
                opened = try open(checked, machines, checkDeadlock: Machine._checksStopping)
            } else {
                opened = try CompositionSide.single(machines, checkDeadlock: Machine._checksStopping)
            }
            guard let side = opened else { return unread.append(name + " (the composer can't take it)") }
            let structRun = try ComposedCheck(side, budget: budget)
            let machineRun = try ComposedCheck(machines, properties: Set(Machine.Property.allCases), budget: budget,
                                               checkDeadlock: Machine._checksStopping)
            let left = "\(machineRun.verdict ?? "-") states \(machineRun.stored.count) edges \(machineRun.edges) "
                + "violated \(machineRun.violated.count) trace \(machineRun.trace.count)"
            let right = "\(structRun.verdict ?? "-") states \(structRun.stored.count) edges \(structRun.edges) "
                + "violated \(structRun.violated.count) trace \(structRun.trace.count)"
            if left == right { return same += 1 }
            differ.append(name)
            print("STRUCT SIDE DIFFERS \(name)\n  machine: \(left)\n  struct:  \(right)")
        } catch {
            differ.append(name)
            print("STRUCT SIDE FAILED \(name): \(error)")
        }
    }

    private static func open<Checked: _CompositionChecked, Machine>(_: Checked.Type, _ machines: [Machine],
                                                                    checkDeadlock: Bool) throws -> CompositionSide? {
        guard let typed = machines as? [Checked] else { return nil }
        return try Checked._compositionSide(typed, checkDeadlock: checkDeadlock)
    }

    static var summary: String {
        for name in unread where name.hasSuffix(")") { print("UNREAD \(name)") }
        return "struct side: \(same) the same as the machine side, \(differ.count) differ, \(unread.count) not read by the composer"
    }
}

/// Ticks between 0 and 1 forever; `ring` can run only at 0, so it is enabled infinitely often but never for good. The
/// whole next step is weakly fair (`@Fair` on the model), which ticking alone keeps. By hand: `rings` holds only when
/// `ring` is strongly fair. TLA+ by hand: project file `fairness/OverlappingFairness.tla`.
@Fair
@TLAModel
struct OverlappingStrongRing {
    private(set) var count = 0
    private(set) var rung = false

    @Action mutating func tick() throws {
        count = 1 - count
    }

    @Fair(.strong) @Action mutating func ring() throws {
        try #when(!rung && count == 0)
        rung = true
    }

    @Eventually var rings: Bool { rung }
}

/// `OverlappingStrongRing` with `ring` only weakly fair. By hand: `rings` breaks, ticking forever.
@Fair
@TLAModel
struct OverlappingWeakRing {
    private(set) var count = 0
    private(set) var rung = false

    @Action mutating func tick() throws {
        count = 1 - count
    }

    @Fair @Action mutating func ring() throws {
        try #when(!rung && count == 0)
        rung = true
    }

    @Eventually var rings: Bool { rung }
}

/// FAIRNESS=1: each overlapping-fairness model through the composed Checker over the author's struct, over the
/// generated machine, and today's `#check`.
enum FairnessRun {
    static let on = ProcessInfo.processInfo.environment["FAIRNESS"] != nil

    static func run() throws {
        try compare(OverlappingStrongRing(), inputs: [.tick, .ring], [try OverlappingStrongRing.Machine.makeMachine()],
                    expected: "held")
        try compare(OverlappingWeakRing(), inputs: [.tick, .ring], [try OverlappingWeakRing.Machine.makeMachine()],
                    expected: "violated")
    }

    static func compare<Model: _LinkedComposable, Machine: StateMachine>(_ model: Model, inputs: [Model._Input],
                                                                         _ machines: [Machine], expected: String) throws {
        let name = String(describing: Model.self)
        guard let side = CompositionSide(model, inputs: inputs, checkDeadlock: false) else {
            return print("\(name): the composer can't read it")
        }
        let structRun = try ComposedCheck(side, budget: 1_000)
        let machineRun = try ComposedCheck(machines, properties: Set(Machine.Property.allCases), budget: 1_000,
                                           checkDeadlock: false)
        let today = try checkReport(named: name, claims: [], failing: [], fairness: nil, maximumStates: 1_000) { machines }
        func words(_ status: TemporalStatus?) -> String {
            switch status {
            case .satisfied: "held"
            case .violated: "violated"
            default: "undecided"
            }
        }
        print("""
            \(name) (by hand: rings \(expected))
              struct side:  rings \(words(structRun.temporal["\(name).rings"])), fairness \
            \(structRun.side.conditions.map { "\($0.strong ? "strong" : "weak") \($0.name)" })
              machine side: rings \(words(machineRun.temporal.first?.value)), fairness \
            \(machineRun.side.promises.map { "\($0.isStrong ? "strong" : "weak") \($0.name)" })
              today:        \(today.claims.map { "\($0.key) \($0.value)" }.sorted()), fairness \(today.fairnessAssumed ?? [])
            """)
    }
}
