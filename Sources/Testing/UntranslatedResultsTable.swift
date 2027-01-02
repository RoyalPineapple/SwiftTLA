import Foundation
import SwiftTLA
import SwiftTLAFormalStrings

/// What a model's untranslated Swift did, written for TLC (`UntranslatedResults`).
///
/// The export writes an action that runs Swift it cannot translate as its translated guards and a lookup: by the state
/// and arguments before the action, the states the action gave. This searches the model once more and writes that
/// table from the model's own compiled steps: every edge of those actions, from each state the search reached. A model
/// whose Swift all translates pays for none of it.
enum UntranslatedResultsTable {
    /// Writes the table beside the exported module and returns the number of rows.
    @discardableResult
    static func write<Machine: StateMachine>(
        _ request: CheckRequest<Machine>, initial: [Machine], maximumStates: Int, to path: String, actions: Set<String>
    ) throws -> Int {
        guard let machine = initial.first, !actions.isEmpty else { return 0 }
        var states: [Machine.Identity] = []
        var projected: [Int: [TLAValue]] = [:]
        var rows: [String: Set<String>] = [:]
        func values(_ id: Int) throws -> [TLAValue] {
            if let known = projected[id] { return known }
            let entries = try machine.formalProjection(of: states[id]).entries.map(\.value)
            projected[id] = entries
            return entries
        }
        var reached: Set<Machine.Identity> = []
        _ = try request.runValidation(
            initialMachines: initial, maximumStates: maximumStates,
            checking: ModelChecks(properties: [], checkDeadlock: false), stopOnViolation: false, stopOnReachability: false,
            fairness: [], fairnessFailure: nil, recording: (retainGraph: false, projectIdentity: false)
        ) { observation in
            switch observation.event {
            case .state(_, let snapshot, _, _, _):
                states.append(snapshot)
                reached.insert(snapshot)
            case .edge(let source, let action, let target):
                let call = try machine.formalCall(for: action)
                guard actions.contains(call.name) else { return }
                let key = TLAValue.tuple([.string(call.name), .tuple(try values(source) + call.arguments)])
                rows[key.description, default: []].insert(TLAValue.tuple(try values(target)).description)
            default:
                break
            }
        }
        try redo(from: initial, reached: reached, actions: actions)
        let module = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let lines = rows.keys.sorted().map { key in "<<\(key), {\(rows[key]!.sorted().joined(separator: ", "))}>>" }
        let text = UntranslatedResults.text(of: String(module.dropLast("_results".count)), rows: lines)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        return lines.count
    }

    /// How many times each reached state's untranslated actions run again, each time on the state rebuilt in new
    /// storage: a Set lists its elements in the order its storage gives, so Swift that leans on that order can give
    /// another result. A sample, as the separate runs are: a difference is a finding, the same results prove nothing.
    static let redos = 4

    struct OrderFinding: Error, CustomStringConvertible {
        let description: String
    }

    /// Runs the untranslated actions again from every state the search reached, on rebuilt copies of the state, and
    /// throws when any copy gives other results.
    private static func redo<Machine: StateMachine>(from initial: [Machine], reached: Set<Machine.Identity>,
                                                    actions: Set<String>) throws {
        guard initial.first is any GeneratedModelFields else { return }
        func results(of machine: Machine) throws -> [String: Set<String>] {
            var found: [String: Set<String>] = [:]
            for (action, next) in try machine.successors() {
                let call = try machine.formalCall(for: action)
                guard actions.contains(call.name) else { continue }
                let key = TLAValue.tuple([.string(call.name), .tuple(call.arguments)]).description
                let target = try machine.formalProjection(of: next.snapshot).entries.map(\.value)
                found[key, default: []].insert(TLAValue.tuple(target).description)
            }
            return found
        }
        var seen: Set<Machine.Identity> = []
        var queue = initial
        while let machine = queue.popLast() {
            guard reached.contains(machine.snapshot), seen.insert(machine.snapshot).inserted else { continue }
            let expected = try results(of: machine)
            for redo in 1...redos {
                let copy = rebuilt(machine, scale: 1 << redo)
                guard try results(of: copy) == expected else {
                    let state = (try? machine.describeForReport(machine.snapshot)) ?? "a reached state"
                    throw OrderFinding(description: "Run again on the same state with its Sets and Dictionaries in new "
                        + "storage, the untranslated Swift gave other results. It leans on the order of a Set or a "
                        + "Dictionary, or on a hash. State: \(state)")
                }
            }
            queue += try machine.successors().map(\.machine)
        }
    }

    private static func rebuilt<Machine>(_ machine: Machine, scale: Int) -> Machine {
        guard let fields = machine as? any GeneratedModelFields else { return machine }
        func rebuild<Fields: GeneratedModelFields>(_ value: Fields) -> Fields {
            var copy = value
            copy._swiftTLARebuildStorage(scale: scale)
            return copy
        }
        return rebuild(fields) as? Machine ?? machine
    }
}
