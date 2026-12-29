import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name

extension SwiftBackend {
    /// The fairness conditions of a model as the composer reads them (`_LinkedComposable._linkedFairness`), from the
    /// gate's resolved marks, which the TLA+ export also writes: the whole next step (`@Fair` on the model), then each
    /// process, then each action the model takes from outside, in the model's order. A process is one condition over
    /// all its steps, as the export's promise is: it owes a turn whenever one of its steps can run. Its steps are the
    /// model's turns, numbered in `processes` order as `_heldTurns` numbers them. What a holder's members and mailboxes
    /// promise is not here: each member writes its own, and the composer gives each mailbox one weak condition.
    ///
    /// Nothing is written for a model the composer can't read the marks of yet: a `@Fairness` group, an `on:`
    /// projection, a family of processes, or a process whose steps are marked differently. Its default, nil, keeps its
    /// temporal claims undecided.
    ///
    /// - Parameters:
    ///   - processes: the model's own processes, whose steps are its turns.
    ///   - turns: the actions of the model's turns in turn order; by default its processes' steps in order.
    ///   - inputs: each action the model takes from outside, by its Swift name, with the pattern of `_Input` that holds
    ///     it (``.`ring` ``).
    package static func linkedFairness(
        of formal: Model, processes: [Model.Process], turns: [Int]? = nil, inputs: [String: String]
    ) -> [String] {
        guard let conditions = fairnessConditions(of: formal, processes: processes, turns: turns, inputs: inputs) else { return [] }
        return linkedFairness(conditions)
    }

    static func linkedFairness(_ conditions: [String]) -> [String] {
        ["""
            public static var _linkedFairness: [SwiftTLA._LinkedFairness<Self>]? {
                [\(conditions.joined(separator: ",\n"))]
            }
            """]
    }

    /// The conditions `linkedFairness` lists, each a `_LinkedFairness` expression; nil for a model whose marks the
    /// composer can't read yet. `turns` are the actions of the model's turns in turn order, when the model numbers them
    /// otherwise than its processes' steps in order; `turnIs` tests `_turn` against a list of turn numbers, for a model
    /// whose `_Turn` is not the number itself.
    static func fairnessConditions(
        of formal: Model, processes: [Model.Process], turns: [Int]? = nil, inputs: [String: String],
        turnIs: (String) -> String = { "[\($0)].contains(_turn)" }
    ) -> [String]? {
        let turns = turns ?? processes.flatMap(\.steps)
        func marks(_ steps: [Int]) -> Set<Model.Fairness> { Set(steps.map { formal.actions[$0].fairness }) }
        guard formal.fairnessGroups.isEmpty, !formal.actions.contains(where: { $0.fairnessProjection != nil }),
              processes.allSatisfy({ $0.family == nil && marks($0.steps).count <= 1 && Set($0.steps).isSubset(of: turns) })
        else { return nil }
        func label(_ name: String?, _ swift: String) -> String { String(reflecting: name ?? swift) }
        var conditions: [String] = []
        if formal.nextFairness != .none {
            conditions.append(".next(strong: \(formal.nextFairness == .strong))")
        }
        for process in processes {
            guard let mark = marks(process.steps).first, mark != .none else { continue }
            let numbers = process.steps.map { step in String(turns.firstIndex(of: step)! + 1) }
            let covers = "if case .turn(let _turn) = $0 { \(turnIs(numbers.joined(separator: ", "))) } else { false }"
            conditions.append(".init(\(label(process.name.tla, process.name.unescapedSwift)), strong: \(mark == .strong), "
                + "covers: { \(covers) })")
        }
        conditions += inputFairness(formal.actions.map { ($0.name, $0.fairness) }, inputs: inputs)
        return conditions
    }

    static func inputFairness(
        _ actions: [(name: Name, fairness: Model.Fairness)], inputs: [String: String]
    ) -> [String] {
        var conditions: [String] = []
        for action in actions where action.fairness != .none {
            guard let input = inputs[action.name.unescapedSwift] else { continue }
            let strong = action.fairness == .strong || action.fairness == .strongEach
            let covers = "if case .input(\(input)) = $0 { true } else { false }"
            // `@Fair(.each)`: one condition for each value of the action's arguments, which the input carries.
            let each = action.fairness == .weakEach || action.fairness == .strongEach
            let arguments = each ? ", each: { if case .input(let _input) = $0 { \"\\(_input)\" } else { \"\" } }" : ""
            conditions.append(".init(\(String(reflecting: action.name.tla ?? action.name.unescapedSwift)), strong: \(strong), "
                + "covers: { \(covers) }\(arguments))")
        }
        return conditions
    }
}
