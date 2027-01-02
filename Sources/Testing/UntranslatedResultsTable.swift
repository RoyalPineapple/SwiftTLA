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
/// and the guards, and takes what these actions write from the results this check recorded.
///
/// The table only reads what the check's own search saw: every edge of those actions, from each state it went through.
/// It never searches itself. When the search stopped at a finding or at its limit, the table says it is incomplete:
/// TLC stops at a row it lacks, and never takes a missing row for a step that can't happen.
final class UntranslatedResultsTable<Machine: StateMachine> {
    private let machine: Machine
    private let actions: Set<String>
    private var states: [Int: Machine.Identity] = [:]
    private var projected: [Int: [TLAValue]] = [:]
    /// By the state the search went through, what each untranslated call gave: `<<action, args>>` to states.
    private var results: [Int: [FormalActionCall: Set<String>]] = [:]
    /// Every state the search took a step from, and the last: a search that stopped may not have finished that one.
    private var sources: Set<Int> = []
    private var lastSource: Int?
    private var concrete: Bool?
    private var exhausted = false

    init?(initial: [Machine], actions: Set<String>) {
        guard let machine = initial.first, !actions.isEmpty else { return nil }
        self.machine = machine
        self.actions = actions
    }

    /// Records the events of the search that decides the check.
    var watch: SearchWatch<Machine> {
        SearchWatch(began: { [unowned self] concrete in
            states = [:]
            projected = [:]
            results = [:]
            sources = []
            lastSource = nil
            exhausted = false
            self.concrete = concrete
        }, observe: { [unowned self] in try observe($0) }, finished: { [unowned self] in exhausted = $0 })
    }

    /// Why the table lacks rows, or nil when the search went through every state.
    var incomplete: String? {
        exhausted ? nil : "the check stopped at its first finding or at its state limit, so the states it had not "
            + "finished have no rows. TLC stops at a missing row. To see the finding in TLC, replay the check's trace."
    }

    /// Runs the untranslated actions again on rebuilt copies of every state the search went through, then writes the
    /// table beside the exported module and returns the number of rows.
    @discardableResult
    func write(to path: String) throws -> Int {
        guard let concrete else { throw NoSearch() }
        // A family's one state has the edges of every member: its rows would give TLC results that no Swift gave.
        guard concrete else { throw Projected() }
        let finished = sources.subtracting(exhausted ? [] : lastSource.map { [$0] } ?? [])
        for (id, snapshot) in states.sorted(by: { $0.key < $1.key }) {
            // A state with no recorded step, or one the search may not have finished, lists its steps here.
            try redo(snapshot, expected: finished.contains(id) ? results[id] ?? [:] : nil)
        }
        var rows: [String: Set<String>] = [:]
        for id in finished {
            for (call, targets) in results[id] ?? [:] {
                let key = TLAValue.tuple([.string(call.name), .tuple(try values(id) + call.arguments)])
                rows[key.description, default: []].formUnion(targets)
            }
        }
        let module = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let lines = rows.keys.sorted().map { key in "<<\(key), {\(rows[key]!.sorted().joined(separator: ", "))}>>" }
        let text = UntranslatedResults.text(of: String(module.dropLast("_results".count)), rows: lines,
                                            incomplete: incomplete)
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
        case .edge(let source, let action, let target):
            sources.insert(source)
            lastSource = source
            let call = try machine.formalCall(for: action)
            guard actions.contains(call.name) else { return }
            results[source, default: [:]][call, default: []].insert(TLAValue.tuple(try values(target)).description)
        default:
            break
        }
    }

    private typealias Call = FormalActionCall

    struct NoSearch: Error, CustomStringConvertible {
        var description: String { "The check's search never reached the results table of its untranslated Swift." }
    }

    struct Projected: Error, CustomStringConvertible {
        var description: String {
            "The check searched one state for each family of equal states (a swap, a VIEW or a linked projection). "
                + "Untranslated Swift needs every state the model itself reaches, so this model can't use one yet."
        }
    }

    struct MissingState: Error, CustomStringConvertible {
        let id: Int
        var description: String { "The search reported an edge from state \(id) before the state itself." }
    }

    struct NotRebuilt: Error, CustomStringConvertible {
        var description: String {
            "The check cannot rebuild every Set and Dictionary this model holds in new storage: one sits inside a struct, "
                + "an enum's payload or a tuple, or the model's state is not one value. So it cannot run the untranslated "
                + "Swift again on rebuilt copies, and untranslated Swift needs that check. Keep Sets and Dictionaries in "
                + "the model's own properties, or in Arrays and Optionals of them."
        }
    }

    struct OrderFinding: Error, CustomStringConvertible {
        let description: String
    }

    /// Runs the untranslated actions again from a reached state, on rebuilt copies of it, and throws when any copy
    /// gives other results than the search saw. `expected` is nil for a state the search took no step from, or may
    /// not have finished: its own steps are listed here.
    private func redo(_ snapshot: Machine.Identity, expected: [Call: Set<String>]?) throws {
        // The fresh-process runs alone can give one order every time, so a state that cannot be rebuilt stops the check.
        guard let state = snapshot as? Machine, state is any GeneratedModelFields else { throw NotRebuilt() }
        let expected = try expected ?? results(of: state)
        for redo in 1...untranslatedRedos {
            guard let copy = rebuilt(state, scale: 1 << redo) else { throw NotRebuilt() }
            guard try results(of: copy) == expected else {
                let text = (try? state.describeForReport(snapshot)) ?? "a reached state"
                throw OrderFinding(description: "Run again on the same state with its Sets and Dictionaries in new "
                    + "storage, the untranslated Swift gave other results. It leans on the order of a Set or a "
                    + "Dictionary, or on a hash. State: \(text)")
            }
        }
    }

    /// What the untranslated actions give from `state`, as the search keeps it: the steps a constraint excludes are
    /// not edges.
    private func results(of state: Machine) throws -> [Call: Set<String>] {
        var found: [Call: Set<String>] = [:]
        for (action, next) in try state.successors() {
            let call = try state.formalCall(for: action)
            guard actions.contains(call.name), try next.satisfiesStateConstraint(),
                  try !Machine.hasActionConstraint || state.satisfiesActionConstraint(to: next) else { continue }
            let target = try state.formalProjection(of: next.snapshot).entries.map(\.value)
            found[call, default: []].insert(TLAValue.tuple(target).description)
        }
        return found
    }

    /// The state with every Set and Dictionary in new storage, or nil when some could not be rebuilt.
    private func rebuilt(_ state: Machine, scale: Int) -> Machine? {
        guard let fields = state as? any GeneratedModelFields else { return nil }
        func rebuild<Fields: GeneratedModelFields>(_ value: Fields) -> Fields? {
            var copy = value
            return copy._swiftTLARebuildStorage(scale: scale) ? copy : nil
        }
        return rebuild(fields) as? Machine
    }
}
