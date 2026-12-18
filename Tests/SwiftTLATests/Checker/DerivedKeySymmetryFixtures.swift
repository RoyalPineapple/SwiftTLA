import Foundation
import SwiftTLA
import SwiftTLAMacros
import Testing

/// `KeyedVisit` with one distinguished key: any configured key may be inserted, but `first` must be
/// inserted first. The configuration names `first`, so a renaming of `Key` that moves it is not a
/// symmetry of this model, although the model is generic over an equality-only `Key`.
@TLAModel
struct RootedVisit<Key: TLAKey> {
    let keys: Set<Key>
    let first: Key

    private(set) var seen: Set<Key> = []
    private(set) var last: [Key] = []

    @Action("insert") mutating func insert(@In(\Self.keys) key: Key) throws {
        try require(!seen.contains(key))
        try require(key == first || seen.contains(first))
        seen.insert(key)
        last.append(key)
    }

    @Invariant("seenIsConfigured") var seenIsConfigured: Bool { seen.isSubset(of: keys) }
}

/// `KeyedVisit` with a temporal property. TLC cannot check a temporal property on a symmetry-reduced
/// graph, so a scenario that selects it gets no symmetry.
@TLAModel
struct SettlingKeyedVisit<Key: TLAKey> {
    let keys: Set<Key>

    private(set) var seen: Set<Key> = []

    @Action("insert") mutating func insert(@In(\Self.keys) key: Key) throws {
        try require(!seen.contains(key))
        seen.insert(key)
    }

    @Invariant("seenIsConfigured") var seenIsConfigured: Bool { seen.isSubset(of: keys) }
    @Temporal("settles") var settles: TemporalProperty { .eventually(seen == keys) }
}

/// This file, which holds the source the compiler reads.
let derivedKeySymmetryFixtures = URL(fileURLWithPath: #filePath)

/// The keys the TLA+ export of a model over model values may permute: the classes TLC's `SYMMETRY`
/// reads from the rendered configuration, or nil when the configuration selects no symmetry.
///
/// This reads TLC's own input, so a test that uses it checks the group TLC would apply.
func declaredKeySymmetryClasses(_ bundle: TLAModuleBundle, typeParameter name: String = "Key") throws -> [[String]]? {
    let cfg = bundle.cfg
    guard cfg.contains("SYMMETRY \(name)Symmetry") else { return nil }
    func line(_ prefix: String) throws -> String {
        let found = try #require(cfg.split(separator: "\n").first { $0.hasPrefix(prefix) }, "\(prefix) in\n\(cfg)")
        return String(found.dropFirst(prefix.count))
    }
    if bundle.tla.contains("\(name)SymmetryClasses") {
        return modelValueSets(try line("CONSTANT \(name)SymmetryClasses = "))
    }
    #expect(bundle.tla.contains("Permutations(\(name))"), "\(bundle.tla)")
    return modelValueSets(try line("CONSTANT \(name) = "))
}

/// The innermost sets of model values in a configuration literal such as `{{k2, k3}, {k4, k5}}`.
private func modelValueSets(_ literal: String) -> [[String]] {
    var sets: [[String]] = []
    var current = ""
    var inside = false
    for character in literal {
        switch character {
        case "{":
            inside = true
            current = ""
        case "}":
            if inside {
                sets.append(current.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            }
            inside = false
        default:
            if inside { current.append(character) }
        }
    }
    return sets
}

/// Every renaming of model values that maps each class onto itself.
func permutations(preserving classes: [[String]]) -> [[String: String]] {
    func orders(_ values: [String]) -> [[String]] {
        guard let first = values.first else { return [[]] }
        return orders(Array(values.dropFirst())).flatMap { rest in
            (0...rest.count).map { position in
                var order = rest
                order.insert(first, at: position)
                return order
            }
        }
    }
    return classes.reduce([[:]]) { partial, members in
        orders(members).flatMap { order in
            partial.map { $0.merging(zip(members, order)) { $1 } }
        }
    }
}

/// `value` with every model value renamed by `renaming`. Written here, apart from the compiler, so that a
/// test using it is an independent witness.
func renamingModelValues(_ value: TLAValue, by renaming: [String: String]) -> TLAValue {
    switch value {
    case .constant(let name): return .constant(renaming[name] ?? name)
    case .int, .bool, .string: return value
    case .set(let members): return .set(Set(members.map { renamingModelValues($0, by: renaming) }))
    case .tuple(let members): return .tuple(members.map { renamingModelValues($0, by: renaming) })
    case .record(let record):
        return .record(TLARecord(record.fields.map { .init($0.name, renamingModelValues($0.value, by: renaming)) }))
    case .function(let entries):
        return .function(Dictionary(uniqueKeysWithValues: entries.map {
            (renamingModelValues($0.key, by: renaming), renamingModelValues($0.value, by: renaming))
        }))
    }
}

/// The first renaming in `group` that is not an automorphism of the generated machine's reachable graph,
/// described, or nil when every one is.
///
/// A renaming `π` is an automorphism when it maps the initial states onto the initial states, the
/// successors of every reachable state `s` onto the successors of `π(s)`, and each state onto a state with
/// the same invariant verdicts. That is the condition under which TLC's `SYMMETRY` is sound for a safety
/// check. The states and steps come from the generated machine; the group comes from the caller.
func firstNonCommutingRenaming<Machine: StateMachine>(
    _ machines: [Machine], group: [[String: String]], checking: ModelChecks<Machine.Property>,
    maximumStates: Int = 10_000
) throws -> String? {
    let graph = try ReachabilityGraph(initialMachines: machines, maximumStates: maximumStates, checking: checking)
    let machine = try #require(machines.first)
    func formal(_ snapshot: Machine.Snapshot) throws -> [String: TLAValue] {
        Dictionary(uniqueKeysWithValues: try machine.formalProjection(of: snapshot).entries.map {
            ($0.token.description, $0.value)
        })
    }
    let transitions = graph.transitions
    var states: [[String: TLAValue]: Machine.Snapshot] = [:]
    for snapshot in transitions.keys { states[try formal(snapshot)] = snapshot }
    let initial = Set(try graph.initialStates.map(formal))
    for renaming in group {
        func renamed(_ state: [String: TLAValue]) -> [String: TLAValue] {
            state.mapValues { renamingModelValues($0, by: renaming) }
        }
        guard Set(initial.map(renamed)) == initial else {
            return "\(renaming) does not map the initial states onto themselves"
        }
        for (snapshot, edges) in transitions {
            let source = try formal(snapshot)
            guard let image = states[renamed(source)] else {
                return "\(renaming) maps reachable state \(source) outside the reachable graph"
            }
            let expected = Set(try edges.map { renamed(try formal($0.target)) })
            let observed = Set(try (transitions[image] ?? []).map { try formal($0.target) })
            guard observed == expected else {
                return "\(renaming) does not commute with the steps from \(source)"
            }
            guard Set(graph.safetyViolations[snapshot] ?? []) == Set(graph.safetyViolations[image] ?? []) else {
                return "\(renaming) changes the invariant verdicts of \(source)"
            }
        }
    }
    return nil
}
