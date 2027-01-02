/// Swift that the export cannot translate still has TLA+: a table of what the check saw it do.
///
/// An action that runs untranslated Swift keeps its guards as TLA+. Its writes come from `SwiftResults`, a function
/// from the action's name with the state and arguments before it, to the set of states the action gave there. `#check`
/// writes the table into `<Module>_results.tla` as it searches; until then the export writes an empty one, so TLC stops
/// at the first such action instead of checking something else. TLC still checks the search, the claims, the fairness
/// and every translated guard against those results, and stops if it reaches a state the check never ran the action
/// from.
public enum UntranslatedResults {
    /// The one operator the results module defines.
    public static let `operator` = "SwiftResults"

    /// The name of the module that holds the table of `module`.
    public static func module(of module: String) -> String { module + "_results" }

    /// The results module with the given rows: each row is TLA+ text `<<<<action, key>>, {state, ...}>>`.
    ///
    /// The rows are a set, and the table a function built from it once: a chain of `@@` as long as a big table
    /// overflows TLC's stack.
    /// `incomplete` says why the table lacks rows: TLC stops at each one it lacks.
    public static func text(of module: String, rows: [String], incomplete: String? = nil) -> String {
        let set = rows.isEmpty ? "{}" : "{\n        " + rows.joined(separator: ",\n        ") + "\n    }"
        let note = incomplete.map { "\\* INCOMPLETE: " + $0 + "\n" } ?? ""
        return """
        ---- MODULE \(Self.module(of: module)) ----
        EXTENDS Integers, Sequences, FiniteSets, TLC
        \\* What #check saw each untranslated action do: by the action, the state before it and its arguments, the
        \\* states it gave. Written by #check; an empty table means no check has run yet.
        \(note)SwiftResultRows ==
            \(set)
        \(Self.operator) == [entry \\in {row[1] : row \\in SwiftResultRows} |->
            UNION {row[2] : row \\in {other \\in SwiftResultRows : other[1] = entry}}]
        ====

        """
    }
}
