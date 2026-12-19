/// The actions that the repeating part of a failed liveness claim could take and never takes. A fairness mark on one of
/// them would rule that behavior out, so the report names each one and the mark that would do it.
///
/// The search that picks the fair cycle stays in `LivenessChecker`. This only reads the cycle it found. Candidate for
/// the planned FairCycleSearch engine model, which would own fair-cycle selection and this reading of it together.
package struct UntakenCycleActions: Equatable, Sendable {
    /// Possible in every state of the repeating part: weak fairness, `@Fair`, rules the cycle out.
    package let alwaysPossible: [String]
    /// Possible in some states of the repeating part and not in others: strong fairness, `@Fair(.strong)`, rules it out.
    package let repeatedlyPossible: [String]

    /// `possible` holds the actions possible in each state of the repeating part, `taken` the actions it takes (nil for
    /// an implicit stutter). An action is named by `name`, so an action with parameters counts as one, as its fairness
    /// mark does. An action that `isFair` already covers, and an action the cycle takes, is left out.
    package init<Action>(possible: [[Action]], taken: [Action?], isFair: (Action) -> Bool, name: (Action) -> String) {
        var fair: Set<String> = []
        let named = possible.map { actions in
            Set(actions.map { action in
                let actionName = name(action)
                if isFair(action) { fair.insert(actionName) }
                return actionName
            })
        }
        let excluded = fair.union(taken.compactMap { $0.map(name) })
        let everywhere = named.dropFirst().reduce(named.first ?? []) { $0.intersection($1) }.subtracting(excluded)
        let somewhere = named.reduce(into: Set<String>()) { $0.formUnion($1) }.subtracting(excluded).subtracting(everywhere)
        alwaysPossible = everywhere.sorted()
        repeatedlyPossible = somewhere.sorted()
    }

    /// The Swift name of an action: its case without arguments, `sell` for `sell(seat: 1)`.
    package static func name(of action: some Any) -> String {
        String(String(describing: action).prefix { $0 != "(" })
    }

    /// One line for each action, in plain English. None when there is no such action.
    package var lines: [String] {
        alwaysPossible.map {
            "`\($0)` stays possible on the repeating part and is never taken. If the caller is sure to take it, mark it `@Fair`."
        } + repeatedlyPossible.map {
            "`\($0)` is possible again and again on the repeating part and is never taken. If the caller is sure to take it, "
                + "mark it `@Fair(.strong)`."
        }
    }
}
