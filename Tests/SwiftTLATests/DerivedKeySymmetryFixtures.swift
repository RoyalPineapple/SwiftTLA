import Foundation
import SwiftTLA
import SwiftTLAMacros
import Testing

/// `KeyedVisit` with one distinguished key: any configured key may be inserted, but `first` must be
/// inserted first. The configuration names `first`, so a renaming of `Key` that moves it is not a
/// symmetry of this model, although the model is generic over an equality-only `Key`.
@TLAModel
enum RootedVisit<Key: TLAKey> {
    struct Configuration: Sendable {
        let keys: Set<Key>
        let first: Key
    }

    struct State {
        var seen: Set<Key> = []
        var last: [Key] = []
    }

    enum Action: Hashable, Sendable {
        case insert(key: Key)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            Do(Action.Label.insert, over: config.keys) { key in
                Guard(!state.seen.contains(key))
                Guard(key == config.first || state.seen.contains(config.first))
                Assign(state.seen, to: state.seen.inserting(key))
                Assign(state.last, to: state.last.appending(key))
            }
            Invariant("seenIsConfigured") { state.seen.isSubset(of: config.keys) }
        }
    }
}

/// `KeyedVisit` with a temporal property. TLC cannot check a temporal property on a symmetry-reduced
/// graph, so a scenario that selects it gets no symmetry.
@TLAModel
enum SettlingKeyedVisit<Key: TLAKey> {
    struct Configuration: Sendable {
        let keys: Set<Key>
    }

    struct State {
        var seen: Set<Key> = []
    }

    enum Action: Hashable, Sendable {
        case insert(key: Key)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            Do(Action.Label.insert, over: config.keys) { key in
                Guard(!state.seen.contains(key))
                Assign(state.seen, to: state.seen.inserting(key))
            }
            Invariant("seenIsConfigured") { state.seen.isSubset(of: config.keys) }
            Eventually("settles", state.seen == config.keys)
        }
    }
}

/// One process for each configured key. Each calls a procedure with its own key. The procedure's `Key`
/// parameter starts at `Key.defaultValue` (`k0` over model values), the one key literal a generic model
/// holds; `k0` is not configured, so no class holds it and every derived permutation leaves it in place.
@TLAModel
enum KeyedHandoff<Key: TLAKey> {
    struct Configuration: Sendable {
        let keys: Set<Key>
    }

    struct State {
        var handled: Set<Key> = []
    }

    enum Step: String, CaseIterable { case enter, handle }
    enum Routine: String, CaseIterable { case handle }

    enum Action: Hashable, Sendable {
        case enter(process: Key)
        case procedure_handle_handle(process: Key)
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "KeyedHandoff") { state, config in
            Algorithm("KeyedHandoff") {
                let handled = state.handled
                Procedure(Routine.handle, parameters: Key.self) { key in
                    Do(Step.handle) {
                        Assign(handled, to: handled.inserting(key))
                        Return()
                    }
                }
                Each(config.keys) { member in
                    Do(Step.enter) { Call(Routine.handle, with: member) }
                }
            }
            Invariant("handledIsConfigured") { state.handled.isSubset(of: config.keys) }
        }
    }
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
