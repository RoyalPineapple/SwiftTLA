import Foundation
import SwiftTLA
import SwiftTLAFormalStrings

/// How many times each reached state's untranslated actions run again, each time on the state rebuilt in new storage:
/// a Set lists its elements in the order its storage gives, so Swift that leans on that order can give another result.
/// A sample, as the separate runs are: a difference is a finding, the same results prove nothing.
let untranslatedRedos = 4

/// What a model's untranslated Swift did, written for TLC (`UntranslatedResults`).
///
/// The export writes an action that runs Swift it cannot translate as its translated guards and a lookup: by the state
/// and arguments before the action, the states the action gave. TLC trusts that lookup: it checks the search, the claims
/// and the guards, and takes what these actions write from the results this check recorded. The table is filled from
/// the check's own search, as it goes: every edge of those actions, from each state it reached. A model whose Swift all
/// translates pays for none of it.
final class UntranslatedResultsTable<Machine: StateMachine> {
    private let machine: Machine
    private let actions: Set<String>
    private var states: [Int: Machine.Identity] = [:]
    private var projected: [Int: [TLAValue]] = [:]
    private var rows: [String: Set<String>] = [:]
    private var everyState = false
    /// Whether every state the table holds was also run again on rebuilt copies.
    private var redone = true

    init?(initial: [Machine], actions: Set<String>) {
        guard let machine = initial.first, !actions.isEmpty else { return nil }
        self.machine = machine
        self.actions = actions
    }

    /// Fills the table from the events of the search that decides the check.
    var watch: SearchWatch<Machine> {
        SearchWatch(began: { [unowned self] in
            states = [:]
            projected = [:]
            rows = [:]
            everyState = false
            redone = true
        }, observe: { [unowned self] in try observe($0) }, finished: { [unowned self] in everyState = $0 })
    }

    /// Writes the table beside the exported module and returns the number of rows. Only when the check's own search
    /// stopped early, at a finding, or kept one state for a family of them, does this search once more, so that TLC
    /// finds every row it reaches on its way to the same finding.
    @discardableResult
    func write(_ request: CheckRequest<Machine>, initial: [Machine], maximumStates: Int, to path: String) throws -> Int {
        if !everyState {
            let watch = watch
            watch.began()
            _ = try request.runValidation(
                initialMachines: initial, maximumStates: maximumStates,
                checking: ModelChecks(properties: [], checkDeadlock: false), stopOnViolation: false,
                stopOnReachability: false, fairness: [], fairnessFailure: nil,
                recording: (retainGraph: false, projectIdentity: false), observe: watch.observe)
        }
        // The fresh-process runs alone can give one order every time, so a state that cannot be rebuilt stops the check.
        guard redone else { throw NotRebuilt() }
        let module = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let lines = rows.keys.sorted().map { key in "<<\(key), {\(rows[key]!.sorted().joined(separator: ", "))}>>" }
        let text = UntranslatedResults.text(of: String(module.dropLast("_results".count)), rows: lines)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        return lines.count
    }

    private func values(_ id: Int) throws -> [TLAValue] {
        if let known = projected[id] { return known }
        guard let state = states[id] else { throw MissingState(id: id) }
        let entries = try machine.formalProjection(of: state).entries.map(\.value)
        projected[id] = entries
        return entries
    }

    private func observe(_ observation: MachineValidationObservation<Machine>) throws {
        switch observation.event {
        case .state(let id, let snapshot, _, _, _):
            states[id] = snapshot
            try redo(snapshot)
        case .edge(let source, let action, let target):
            let call = try machine.formalCall(for: action)
            guard actions.contains(call.name) else { return }
            let key = TLAValue.tuple([.string(call.name), .tuple(try values(source) + call.arguments)])
            rows[key.description, default: []].insert(TLAValue.tuple(try values(target)).description)
        default:
            break
        }
    }

    struct MissingState: Error, CustomStringConvertible {
        let id: Int
        var description: String { "The search reported an edge from state \(id) before the state itself." }
    }

    struct NotRebuilt: Error, CustomStringConvertible {
        var description: String {
            "This model's state is not one value the check can rebuild with its Sets and Dictionaries in new storage, "
                + "so it cannot run its untranslated Swift again on rebuilt copies. Untranslated Swift needs that check."
        }
    }

    struct OrderFinding: Error, CustomStringConvertible {
        let description: String
    }

    /// Runs the untranslated actions again from a reached state, on rebuilt copies of it, and throws when any copy
    /// gives other results.
    private func redo(_ snapshot: Machine.Identity) throws {
        guard let state = snapshot as? Machine, state is any GeneratedModelFields else {
            redone = false
            return
        }
        let expected = try results(of: state)
        for redo in 1...untranslatedRedos {
            guard try results(of: rebuilt(state, scale: 1 << redo)) == expected else {
                let text = (try? state.describeForReport(snapshot)) ?? "a reached state"
                throw OrderFinding(description: "Run again on the same state with its Sets and Dictionaries in new "
                    + "storage, the untranslated Swift gave other results. It leans on the order of a Set or a "
                    + "Dictionary, or on a hash. State: \(text)")
            }
        }
    }

    private func results(of state: Machine) throws -> [String: Set<String>] {
        var found: [String: Set<String>] = [:]
        for (action, next) in try state.successors() {
            let call = try state.formalCall(for: action)
            guard actions.contains(call.name) else { continue }
            let key = TLAValue.tuple([.string(call.name), .tuple(call.arguments)]).description
            let target = try state.formalProjection(of: next.snapshot).entries.map(\.value)
            found[key, default: []].insert(TLAValue.tuple(target).description)
        }
        return found
    }

    private func rebuilt(_ state: Machine, scale: Int) -> Machine {
        guard let fields = state as? any GeneratedModelFields else { return state }
        func rebuild<Fields: GeneratedModelFields>(_ value: Fields) -> Fields {
            var copy = value
            copy._swiftTLARebuildStorage(scale: scale)
            return copy
        }
        return rebuild(fields) as? Machine ?? state
    }
}
