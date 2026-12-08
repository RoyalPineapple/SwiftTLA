import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum QuantifiedDictionaryReadModel {
    typealias Row = Dictionary<Int, Int>

    struct State {
        var values: [Int: Int]
        var grid: [Int: [Int: Int]]
        var zero: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "QuantifiedDictionaryReadModel") { (initialScope: SpecificationScope) in
            let keys = IntRange(0, through: 1)
            let state = State.initially(in: initialScope,
                values: .value(Dictionary<Int, Int>.mapping(over: keys) { k in k.expr }),
                grid: .value(Dictionary<Int, Row>.mapping(over: keys) { row in
                Dictionary<Int, Int>.mapping(over: keys) { column in row * 10 + column }
            }))
            let missing = IntRange(2, through: 2)

            Do(Action.stay) { Skip() }
            Invariant("guarded") {
                IntRange(0, through: 2).allSatisfy { k in
                    k == 2 || (state.values[k] >= 0 && state.values[k] == k)
                }
            }
            Invariant("cells") {
                keys.allSatisfy { row in keys.allSatisfy { column in
                    state.grid[row][column] == row * 10 + column && state.grid[column][row] == column * 10 + row
                        && state.grid[row][column] >= 0 && state.grid[column][row] >= 0
                } }
            }
            Invariant("arithmeticFirst") {
                missing.allSatisfy { k in
                    1 / state.zero == 1 && (state.values[k] >= 0 && state.values[k] == k)
                }
            }
            Invariant("lookupFirst") {
                missing.allSatisfy { k in
                    (state.values[k] >= 0 && state.values[k] == k) && 1 / state.zero == 1
                }
            }
        }
    }
}

@TLAModel
enum QualifiedFieldRead {
    struct State { var value: Int = 2 }
    enum Action: String, CaseIterable, Sendable { case stay }
    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.stay) { Skip() }
            Invariant("separateBindings") {
                Set<Int>([1]).contains { value in state.value > value }
                Set<Int>([1]).mapping { value in value + state.value }.contains(3)
            }
        }
    }
}
