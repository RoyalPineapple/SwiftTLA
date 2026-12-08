import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum CheckedSummationOverflowModel: Sendable {
    struct State {
        var values: [Int: Int]
        var total: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case sum
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedSummationOverflowModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                values: .value([0: 9223372036854775807, 1: 1, 2: 1]))
            Import(FunctionsModule.module)

            Do(Action.sum) {
                Assign(state.total, to: Sum(state.values, over: Set<Int>([0, 1, 2])))
            }
        }
    }
}

@TLAModel
enum CheckedSummationMissingFunctionValueModel: Sendable {
    struct State {
        var values: [Int: Int]
        var total: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case sum
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedSummationMissingFunctionValueModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                values: .value([0: 2]))
            Import(FunctionsModule.module)

            Do(Action.sum) {
                Assign(state.total, to: Sum(state.values, over: Set<Int>([0, 1])))
            }
        }
    }
}
