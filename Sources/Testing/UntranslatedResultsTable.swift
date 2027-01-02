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
        _ = try request.runValidation(
            initialMachines: initial, maximumStates: maximumStates,
            checking: ModelChecks(properties: [], checkDeadlock: false), stopOnViolation: false, stopOnReachability: false,
            fairness: [], fairnessFailure: nil, recording: (retainGraph: false, projectIdentity: false)
        ) { observation in
            switch observation.event {
            case .state(_, let snapshot, _, _, _):
                states.append(snapshot)
            case .edge(let source, let action, let target):
                let call = try machine.formalCall(for: action)
                guard actions.contains(call.name) else { return }
                let key = TLAValue.tuple([.string(call.name), .tuple(try values(source) + call.arguments)])
                rows[key.description, default: []].insert(TLAValue.tuple(try values(target)).description)
            default:
                break
            }
        }
        let module = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let lines = rows.keys.sorted().map { key in "<<\(key), {\(rows[key]!.sorted().joined(separator: ", "))}>>" }
        let text = UntranslatedResults.text(of: String(module.dropLast("_results".count)), rows: lines)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        return lines.count
    }
}
